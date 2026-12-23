create or replace function public.crown_ring_season_stats(p_member uuid,p_year integer)
returns table(normal_rating integer,current_rating integer,peak_rating integer,games_played integer,bonus integer)
language sql stable set search_path='' as $$
with events as (
 select r.play_date as day,1 as kind,r.created_at as stamp,r.id,public.crown_ring_delta(r.net_change) as normal_delta,0 as bonus_delta
 from public.ring_rating_results r where r.member_id=p_member and r.play_date>=make_date(p_year,1,1) and r.play_date<make_date(p_year+1,1,1)
 union all
 select d.business_date,0,min(d.drawn_at),null::uuid,0,1
 from public.daily_gacha_draws d where p_year>=2027 and d.member_id=p_member and d.business_date>=make_date(p_year,1,1) and d.business_date<make_date(p_year+1,1,1)
 group by d.business_date
), progress as (
 select *,1500+sum(normal_delta+bonus_delta) over(order by day,kind,stamp,id rows unbounded preceding) as running from events
)
select (1500+coalesce(sum(normal_delta),0))::int,(1500+coalesce(sum(normal_delta+bonus_delta),0))::int,greatest(1500,coalesce(max(running),1500))::int,count(*) filter(where kind=1)::int,coalesce(sum(bonus_delta),0)::int from progress
$$;
revoke all on function public.crown_ring_season_stats(uuid,integer) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.crown_ring_year_leaderboard(p_year integer)
 RETURNS TABLE(member_id uuid, display_name text, current_rating integer, games_played integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
 select m.id,coalesce(nullif(m.nickname,''),nullif(m.display_name,''),'PLAYER')::text,s.current_rating,s.games_played
 from public.members m cross join lateral public.crown_ring_season_stats(m.id,p_year) s
 where p_year between 2026 and public.crown_rating_year() and (p_year=2026 or m.status='active') and s.games_played>0
 order by s.current_rating desc,s.normal_rating desc,s.games_played desc,2 asc
$function$;

CREATE OR REPLACE FUNCTION public.crown_poker_year_leaderboard(p_year integer)
 RETURNS TABLE(member_id uuid, display_name text, current_rating integer, games_played integer, current_rank text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
 select m.id,coalesce(nullif(m.nickname,''),nullif(m.display_name,''),'PLAYER')::text,s.current_rating,s.games_played,s.current_rank
 from public.members m cross join lateral public.crown_poker_season_stats(m.id,p_year) s
 where p_year between 2026 and public.crown_rating_year() and ((p_year=2026 and m.registered_at < timestamptz '2027-01-01 05:00+09' and exists(select 1 from public.poker_rating_profiles p where p.member_id=m.id)) or (p_year>=2027 and m.status='active'))
 order by s.current_rating desc,s.normal_rating desc,s.games_played desc,2 asc
$function$;

create or replace function public.crown_year_bonus_leaderboard(p_year integer,p_format text)
returns table(member_id uuid, display_name text, current_rating integer, normal_rating integer, bonus integer, games_played integer, current_rank text, place integer)
language sql stable security definer set search_path='' as $$
with scores as (
 select m.id,coalesce(nullif(m.nickname,''),nullif(m.display_name,''),'PLAYER')::text as name,s.current_rating,s.normal_rating,s.bonus,s.games_played,s.current_rank
 from public.members m cross join lateral public.crown_poker_season_stats(m.id,p_year) s
 where p_format='tournament' and p_year between 2027 and public.crown_rating_year() and m.status='active'
 union all
 select m.id,coalesce(nullif(m.nickname,''),nullif(m.display_name,''),'PLAYER')::text,s.current_rating,s.normal_rating,s.bonus,s.games_played,null::text
 from public.members m cross join lateral public.crown_ring_season_stats(m.id,p_year) s
 where p_format='ring' and p_year between 2027 and public.crown_rating_year() and m.status='active' and s.games_played>0
)
select s.id,s.name,s.current_rating,s.normal_rating,s.bonus,s.games_played,s.current_rank,(rank() over(order by s.current_rating desc,s.normal_rating desc))::int from scores s
order by s.current_rating desc,s.normal_rating desc,s.name,s.id
$$;
revoke all on function public.crown_year_bonus_leaderboard(integer,text) from public,anon,authenticated;
grant execute on function public.crown_year_bonus_leaderboard(integer,text) to anon,authenticated;

CREATE OR REPLACE FUNCTION public.crown_weekly_calc(p_week date, p_format text, p_as_of date)
 RETURNS TABLE(member_id uuid, place integer, display_name text, delta bigint, normal_delta bigint, gacha_bonus bigint, play_count bigint, average_rank numeric, ring_net bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with tour as (
 select r.member_id, sum(r.rating_change)::bigint as normal_delta,count(*) as play_count,avg(r.finish_rank) as average_rank
 from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id
 where p_format='tournament' and t.event_date between p_week and least(p_week+6,p_as_of)
 group by r.member_id
), gacha as (
 select d.member_id,count(distinct d.business_date) as bonus
 from public.daily_gacha_draws d
 where p_format in ('tournament','ring') and d.business_date between p_week and least(p_week+6,p_as_of)
 group by d.member_id
), ring as (
 select r.member_id,sum(public.crown_ring_delta(r.net_change))::bigint as normal_delta,
 count(*) as play_count,sum(r.net_change)::bigint as ring_net
 from public.ring_rating_results r
 where p_format='ring' and r.play_date between p_week and least(p_week+6,p_as_of)
 group by r.member_id
), scores as (
 select t.member_id,t.normal_delta,coalesce(g.bonus,0)::bigint as gacha_bonus,t.play_count,t.average_rank,null::bigint as ring_net
 from tour t left join gacha g on g.member_id=t.member_id
 union all
 select r.member_id,r.normal_delta,coalesce(g.bonus,0)::bigint,r.play_count,null::numeric,r.ring_net from ring r left join gacha g on g.member_id=r.member_id
)
select s.member_id,(rank() over(order by s.normal_delta+s.gacha_bonus desc,s.normal_delta desc,s.average_rank asc nulls last,s.ring_net desc nulls last))::integer,
 coalesce(nullif(m.nickname,''),nullif(m.display_name,''),'PLAYER'),s.normal_delta+s.gacha_bonus,s.normal_delta,s.gacha_bonus,s.play_count,s.average_rank,s.ring_net
 from scores s join public.members m on m.id=s.member_id where m.status='active'
$function$;

CREATE OR REPLACE FUNCTION public.daily_gacha(p_qr_token text, p_draw boolean DEFAULT false)
 RETURNS TABLE(prize_name text, business_date date, expires_at timestamp with time zone, used_at timestamp with time zone, drawn_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 v_member uuid;
 v_date date:=((now() at time zone 'Asia/Tokyo')-interval '5 hours')::date;
 v_exp timestamptz:=((v_date+1)::timestamp+interval '5 hours') at time zone 'Asia/Tokyo';
 v_rating int:=1500;v_ring int:=1500;v_tournament int;v_rank int;
 v_total int;v_pick int;v_prize record;v_row record;
begin
 if nullif(btrim(p_qr_token),'') is null then raise exception '会員情報がありません';end if;
 select m.id into v_member from public.members m where m.qr_token::text=btrim(p_qr_token);
 if v_member is null then raise exception '会員情報を確認できません';end if;
 perform pg_advisory_xact_lock(hashtextextended(v_member::text,918273));
 if p_draw and not exists(select 1 from public.daily_gacha_draws d where d.member_id=v_member and d.business_date=v_date) then
  if public.crown_rating_year()>=2027 then
   select s.current_rating into v_tournament from public.crown_poker_season_stats(v_member,public.crown_rating_year()) s where s.games_played>=5;
   select s.current_rating into v_ring from public.crown_ring_season_stats(v_member,public.crown_rating_year()) s;
 else
 select p.current_rating into v_tournament from public.poker_rating_profiles p
  where p.member_id=v_member and p.enabled=true and p.games_played>=5;
  -- Ring rating uses the same change brackets as the customer MY RING display.
  for v_row in select r.net_change from public.ring_rating_results r
   where r.member_id=v_member order by r.play_date,r.created_at loop
   v_ring:=v_ring+case
    when coalesce(v_row.net_change,0)=0 then 0
    when abs(v_row.net_change)>=100000 then 40*sign(v_row.net_change)
    when abs(v_row.net_change)>=50000 then 30*sign(v_row.net_change)
    when abs(v_row.net_change)>=30000 then 20*sign(v_row.net_change)
    when abs(v_row.net_change)>=10000 then 10*sign(v_row.net_change)
    else 5*sign(v_row.net_change) end;
  end loop;
  -- Use the higher CURRENT rating of the two game formats.
   end if;
 v_rating:=greatest(coalesce(v_tournament,1500),v_ring);
  v_rank:=case when v_rating>=1800 then 5 when v_rating>=1700 then 4
   when v_rating>=1600 then 3 when v_rating>=1500 then 2
   when v_rating>=1400 then 1 else 0 end;
  select coalesce(sum(coalesce(w.weight,p.weight)),0)::int into v_total
  from public.daily_gacha_prizes p
  left join public.daily_gacha_rank_weights w on w.prize_id=p.id and w.rank_level=v_rank
  where p.active;
  if v_total<>100 then raise exception 'ガチャ確率の合計が100%%ではありません（ランク%: %）',v_rank,v_total;end if;
  v_pick:=floor(random()*v_total)::int;
  select q.id,q.name into v_prize from (
   select p.id,p.name,sum(coalesce(w.weight,p.weight)) over(order by p.id) as cutoff
   from public.daily_gacha_prizes p
   left join public.daily_gacha_rank_weights w on w.prize_id=p.id and w.rank_level=v_rank
   where p.active
  ) q where q.cutoff>v_pick order by q.cutoff limit 1;
  insert into public.daily_gacha_draws(member_id,business_date,prize_id,prize_name,expires_at)
  values(v_member,v_date,v_prize.id,v_prize.name,v_exp)
  on conflict on constraint daily_gacha_draws_member_id_business_date_key do nothing;
 end if;
 return query select d.prize_name,d.business_date,d.expires_at,d.used_at,d.drawn_at
 from public.daily_gacha_draws d where d.member_id=v_member and d.business_date=v_date limit 1;
end $function$;

CREATE OR REPLACE FUNCTION public.gacha_current_bonus(p_qr_token text)
 RETURNS TABLE(rating integer, rank_level integer, rank_name text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_member uuid;v_tournament int;v_ring int:=1500;v_rating int;v_rank int;v_row record;
begin
 select m.id into v_member from public.members m where m.qr_token::text=btrim(p_qr_token);
 if v_member is null then raise exception '会員情報を確認できません';end if;
 if public.crown_rating_year()>=2027 then
   select s.current_rating into v_tournament from public.crown_poker_season_stats(v_member,public.crown_rating_year()) s where s.games_played>=5;
   select s.current_rating into v_ring from public.crown_ring_season_stats(v_member,public.crown_rating_year()) s;
 else
 select p.current_rating into v_tournament from public.poker_rating_profiles p
 where p.member_id=v_member and p.enabled=true and p.games_played>=5;
 for v_row in select r.net_change from public.ring_rating_results r
  where r.member_id=v_member order by r.play_date,r.created_at loop
  v_ring:=v_ring+case
   when coalesce(v_row.net_change,0)=0 then 0
   when abs(v_row.net_change)>=100000 then 40*sign(v_row.net_change)
   when abs(v_row.net_change)>=50000 then 30*sign(v_row.net_change)
   when abs(v_row.net_change)>=30000 then 20*sign(v_row.net_change)
   when abs(v_row.net_change)>=10000 then 10*sign(v_row.net_change)
   else 5*sign(v_row.net_change) end;
 end loop;
  end if;
 v_rating:=greatest(coalesce(v_tournament,1500),v_ring);
 v_rank:=case when v_rating>=1800 then 5 when v_rating>=1700 then 4 when v_rating>=1600 then 3 when v_rating>=1500 then 2 when v_rating>=1400 then 1 else 0 end;
 return query select v_rating,v_rank,(array['BRONZE','SILVER','GOLD','PLATINUM','DIAMOND','CROWN'])[v_rank+1];
end $function$;

CREATE OR REPLACE FUNCTION public.crown_theme_profile(p_qr_token text, p_selected_theme text DEFAULT NULL::text)
 RETURNS TABLE(peak_level integer, selected_theme text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
 v_member uuid;v_rating integer;v_peak integer:=0;v_level integer:=0;
 v_row record;v_year integer;v_last_year integer;v_selected text;v_current text;v_names text[]:=array['BRONZE','SILVER','GOLD','PLATINUM','DIAMOND','CROWN'];
begin
 select m.id into v_member from public.members m where m.qr_token::text=btrim(p_qr_token);
 if v_member is null then raise exception '会員情報を確認できません';end if;

 select greatest(coalesce(p.peak_rating,0),coalesce(p.current_rating,0)) into v_rating
 from public.poker_rating_profiles p where p.member_id=v_member and p.enabled=true and p.games_played>=5;
 if found then v_peak:=greatest(v_peak,coalesce(v_rating,0));end if;

 -- Reconstruct ring rating using the same day-by-day rule as the customer app.
 v_rating:=1500;
 for v_row in select r.net_change,extract(year from r.play_date)::integer as season_year from public.get_member_ring_rating_by_qr(p_qr_token::uuid) r where r.play_date < make_date(public.crown_rating_year()+1,1,1) order by r.play_date,r.created_at loop
  if v_last_year is distinct from v_row.season_year then v_rating:=1500;v_last_year:=v_row.season_year;end if;
  v_rating:=v_rating+case
   when coalesce(v_row.net_change,0)=0 then 0
   when abs(v_row.net_change)>=100000 then 40*sign(v_row.net_change)
   when abs(v_row.net_change)>=50000 then 30*sign(v_row.net_change)
   when abs(v_row.net_change)>=30000 then 20*sign(v_row.net_change)
   when abs(v_row.net_change)>=10000 then 10*sign(v_row.net_change)
   else 5*sign(v_row.net_change) end;
  v_peak:=greatest(v_peak,v_rating);
 end loop;
 for v_year in select distinct p.season_year from public.poker_rating_year_profiles p where p.member_id=v_member and p.season_year<=public.crown_rating_year() loop
  select s.peak_rating into v_rating from public.crown_poker_season_stats(v_member,v_year) s where s.games_played>=5;
  if found then v_peak:=greatest(v_peak,coalesce(v_rating,0));end if;
 end loop;
 for v_year in select distinct extract(year from day)::integer from (
  select r.play_date as day from public.ring_rating_results r where r.member_id=v_member
  union select d.business_date from public.daily_gacha_draws d where d.member_id=v_member
 ) q where day>=date '2027-01-01' and day<make_date(public.crown_rating_year()+1,1,1) loop
  select s.peak_rating into v_rating from public.crown_ring_season_stats(v_member,v_year) s;
  v_peak:=greatest(v_peak,coalesce(v_rating,0));
 end loop;
 v_level:=case when v_peak>=1800 then 5 when v_peak>=1700 then 4 when v_peak>=1600 then 3 when v_peak>=1500 then 2 when v_peak>=1400 then 1 else 0 end;

 insert into public.member_theme_preferences(member_id,peak_level,selected_theme)
 values(v_member,v_level,v_names[v_level+1])
 on conflict(member_id) do update set
 peak_level=greatest(public.member_theme_preferences.peak_level,excluded.peak_level),
 updated_at=now();

 select p.peak_level,p.selected_theme into v_level,v_current
 from public.member_theme_preferences p where p.member_id=v_member for update;

 if p_selected_theme is not null then
  if not (p_selected_theme=any(v_names)) or array_position(v_names,p_selected_theme)>v_level+1 then
   raise exception '未獲得のテーマは選択できません';
  end if;
  update public.member_theme_preferences p set selected_theme=p_selected_theme,updated_at=now() where p.member_id=v_member;
  v_current:=p_selected_theme;
 elsif array_position(v_names,v_current)>v_level+1 then
  v_current:=v_names[v_level+1];
  update public.member_theme_preferences p set selected_theme=v_current where p.member_id=v_member;
 end if;
 return query select v_level,v_current;
end $function$;

create or replace function public.crown_staff_month_rating_breakdown(p_month date)
returns table(member_id uuid,delta integer,normal_delta integer)
language plpgsql stable security definer set search_path='' as $$
begin
 if not exists(select 1 from public.staff where auth_user_id=auth.uid() and active) then raise exception 'staff only';end if;
 if p_month is null or p_month<>date_trunc('month',p_month)::date or p_month<date '2027-01-01' then raise exception 'invalid month';end if;
 return query select q.member_id,sum(q.normal_delta+q.bonus)::int,sum(q.normal_delta)::int from (
 select r.member_id,r.rating_change normal_delta,0 bonus from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id where t.event_date>=p_month and t.event_date<(p_month+interval '1 month')::date
 union all select d.member_id,0,1 from public.daily_gacha_draws d where d.business_date>=p_month and d.business_date<(p_month+interval '1 month')::date
 ) q group by q.member_id;
end $$;
revoke all on function public.crown_staff_month_rating_breakdown(date) from public,anon,authenticated;
grant execute on function public.crown_staff_month_rating_breakdown(date) to authenticated;