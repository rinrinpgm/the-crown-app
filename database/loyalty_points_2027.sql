-- CROWN Rating: loyalty programme, effective business day 2027-01-01 (05:00 JST).
-- All old rating, draw, stamp and reward rows remain intact. No retroactive grants.
create table public.crown_point_redemptions (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references public.members(id),
 request_id uuid not null,
 kind text not null,
 points integer not null,
 redeemed_on date not null check(redeemed_on>=date '2027-01-01'),
 redeemed_at timestamptz not null default now(),
 reward_id uuid not null unique references public.crown_reward_grants(id),
 unique(member_id,request_id),
 unique(id,member_id),
 check((kind,points) in (('point_drink_ticket',10),('point_unlimited_drink',20),('point_tour_3000',30),('point_tour_5000',40)))
);
create table public.crown_point_credits (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references public.members(id),
 source_type text not null check(source_type in ('gacha','visit')),
 source_day date not null check(source_day>=date '2027-01-01'),
 earned_on date not null check(earned_on>=source_day),
 earned_at timestamptz not null default now(),
 expires_on date not null check(expires_on=(earned_on+interval '1 month')::date),
 valid boolean not null default true,
 corrected_at timestamptz,
 redemption_id uuid,
 unique(member_id,source_type,source_day),
 foreign key(redemption_id,member_id) references public.crown_point_redemptions(id,member_id)
);
create index crown_point_credit_available_idx on public.crown_point_credits(member_id,expires_on,earned_at,id) where valid and redemption_id is null;
create index crown_point_credit_redemption_idx on public.crown_point_credits(redemption_id) where redemption_id is not null;
create index crown_point_redemption_member_idx on public.crown_point_redemptions(member_id,redeemed_at desc);
alter table public.crown_point_credits enable row level security;
alter table public.crown_point_redemptions enable row level security;
revoke all on public.crown_point_credits,public.crown_point_redemptions from public,anon,authenticated;

-- Extend existing single-use ticket system, preserving all previous types and constraints.
alter table public.crown_reward_grants drop constraint crown_reward_grants_kind_check,drop constraint crown_reward_grants_source_type_check,drop constraint crown_reward_grants_check1;
alter table public.crown_reward_grants
 add constraint crown_reward_grants_kind_check check(kind in ('stamp_gacha_1','stamp_gacha_2','stamp_voucher_3000','stamp_drink','stamp_voucher_5000','weekly_tour_half','weekly_tour_ticket','weekly_ring_5000','weekly_ring_3000','point_drink_ticket','point_unlimited_drink','point_tour_3000','point_tour_5000')),
 add constraint crown_reward_grants_source_type_check check(source_type in ('stamp','weekly','point')),
 add constraint crown_reward_grants_check1 check(
 (source_type='stamp' and stamp_card_no is not null and stamp_milestone in (3,5,10,15,20) and week_start is null and category is null and awarded_place is null)
 or (source_type='weekly' and stamp_card_no is null and stamp_milestone is null and week_start>=date '2027-01-04' and category in ('tournament','ring') and awarded_place in (1,2))
 or (source_type='point' and kind in ('point_drink_ticket','point_unlimited_drink','point_tour_3000','point_tour_5000') and stamp_card_no is null and stamp_milestone is null and week_start is null and category is null and awarded_place is null and use_mode='single')),
 add constraint crown_reward_grants_point_kind_check check((source_type='point')=(kind in ('point_drink_ticket','point_unlimited_drink','point_tour_3000','point_tour_5000')));

-- The same per-member transaction lock is used by sync, grant and exchange.
create function public.crown_point_lock(p_member uuid) returns void
language sql set search_path='' as $$
 select pg_advisory_xact_lock(hashtextextended(p_member::text,78463021))
$$;

create function public.crown_point_sync_visits(p_member uuid) returns void
language plpgsql set search_path='' as $$
declare d date:=public.crown_stamp_business_date(); v_days date[];
begin
 if d<date '2027-01-01' or p_member is null then return; end if;
 if not exists(select 1 from public.members m where m.id=p_member and m.status='active') then return;end if;
 perform public.crown_point_lock(p_member);
 select coalesce(array_agg(v.day),array[]::date[]) into v_days from (
 select t.event_date as day from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id
 where r.member_id=p_member and t.event_date between date '2027-01-01' and d
 union
 select r.play_date from public.ring_rating_results r where r.member_id=p_member and r.play_date between date '2027-01-01' and d
 ) v;
 insert into public.crown_point_credits(member_id,source_type,source_day,earned_on,expires_on)
 select p_member,'visit',day,d,(d+interval '1 month')::date from unnest(v_days) day
 on conflict(member_id,source_type,source_day) do nothing;
 -- Preserve original expiration and consumed history even when dates are corrected.
 update public.crown_point_credits c set valid=(c.source_day=any(v_days)),corrected_at=now()
 where c.member_id=p_member and c.source_type='visit' and c.valid is distinct from (c.source_day=any(v_days));
 -- Consumed invalid visits flag the existing ticket for admin review; do not cancel automatically.
 update public.crown_reward_grants g set review_key=(
 select 'point:visit:'||string_agg(c.source_day::text,',' order by c.source_day) from public.crown_point_redemptions r
 join public.crown_point_credits c on c.redemption_id=r.id and not c.valid
 where r.reward_id=g.id
 )
 where g.member_id=p_member and g.source_type='point' and g.revoked_at is null;
end $$;

-- Existing deferred result/date triggers call this function, so visit detection stays atomic.
create or replace function public.crown_stamp_sync(p_member uuid) returns void
language plpgsql security definer set search_path='' as $$
begin
 if public.crown_stamp_business_date()<date '2027-01-01' then return;end if;
 perform pg_advisory_xact_lock(9272027,1);
 perform public.crown_point_sync_visits(p_member);
end $$;
-- Retire old milestone issuance without deleting previous rows or changing old ticket validity.
create or replace function public.crown_reward_stamp_sync(p_member uuid) returns void
language plpgsql set search_path='' as $$ begin return; end $$;

-- Gacha credit on successful INSERT only; repeated reads/draw requests cannot award twice.
create function public.crown_point_gacha_credit() returns trigger
language plpgsql security definer set search_path='' as $$
declare d date:=public.crown_stamp_business_date();
begin
 if new.business_date>=date '2027-01-01' and new.business_date<=d
 and exists(select 1 from public.members m where m.id=new.member_id and m.status='active') then
  perform public.crown_point_lock(new.member_id);
  insert into public.crown_point_credits(member_id,source_type,source_day,earned_on,expires_on)
  values(new.member_id,'gacha',new.business_date,d,(d+interval '1 month')::date)
  on conflict(member_id,source_type,source_day) do nothing;
 end if;
 return new;
end $$;
create trigger crown_point_gacha_insert after insert on public.daily_gacha_draws
 for each row execute function public.crown_point_gacha_credit();

-- Balance and expiry buckets are computed on the server, with no expiry job required.
create function public.crown_point_payload(p_member uuid) returns jsonb
language plpgsql set search_path='' as $$
declare d date:=public.crown_stamp_business_date(); credits jsonb; exchanges jsonb; buckets jsonb; n integer; g boolean; v boolean;
begin
 if d<date '2027-01-01' then return jsonb_build_object('enabled',false,'balance',0,'business_date',d);end if;
 perform public.crown_point_sync_visits(p_member);
 select count(*)::int into n from public.crown_point_credits c where c.member_id=p_member and c.valid and c.redemption_id is null and c.expires_on>d;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.expires_on),'[]'::jsonb) into buckets from (
 select c.expires_on,count(*)::int as points from public.crown_point_credits c where c.member_id=p_member and c.valid and c.redemption_id is null and c.expires_on>d group by c.expires_on
 ) q;
 select exists(select 1 from public.crown_point_credits c where c.member_id=p_member and c.source_type='gacha' and c.source_day=d and c.valid),
 exists(select 1 from public.crown_point_credits c where c.member_id=p_member and c.source_type='visit' and c.source_day=d and c.valid) into g,v;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.earned_at desc,q.id),'[]'::jsonb) into credits from (
 select c.id,c.source_type,c.source_day,c.earned_on,c.earned_at,c.expires_on,
 case when c.redemption_id is not null and not c.valid then 'review' when c.redemption_id is not null then 'spent' when not c.valid then 'corrected' when c.expires_on<=d then 'expired' else 'available' end as status
 from public.crown_point_credits c where c.member_id=p_member order by c.earned_at desc,c.id limit 180
 ) q;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.redeemed_at desc),'[]'::jsonb) into exchanges from (
 select r.kind,r.points,r.redeemed_on,r.redeemed_at,r.reward_id from public.crown_point_redemptions r where r.member_id=p_member order by r.redeemed_at desc limit 100
 ) q;
 return jsonb_build_object('enabled',true,'business_date',d,'balance',n,'gacha_today',g,'visit_today',v,'expiry_buckets',buckets,'credits',credits,'exchanges',exchanges);
end $$;
create function public.crown_points_member(p_qr_token uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare mid uuid:=public.crown_reward_member_id(p_qr_token);
begin
 if mid is null then raise exception 'Member not found' using errcode='42501';end if;
 return public.crown_point_payload(mid);
end $$;
create function public.crown_points_staff(p_member_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if public.crown_weekly_staff_id(false) is null then raise exception 'Staff only' using errcode='42501';end if;
 if not exists(select 1 from public.members where id=p_member_id) then raise exception 'Member not found';end if;
 return public.crown_point_payload(p_member_id);
end $$;

create function public.crown_point_exchange(p_qr_token uuid,p_kind text,p_request_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare mid uuid:=public.crown_reward_member_id(p_qr_token); d date:=public.crown_stamp_business_date(); cost integer; rid uuid; eid uuid; picked uuid[]; prev public.crown_point_redemptions%rowtype;
begin
 if mid is null then raise exception 'Member not found' using errcode='42501';end if;
 if d<date '2027-01-01' then raise exception 'Not started';end if;
 cost:=case p_kind when 'point_drink_ticket' then 10 when 'point_unlimited_drink' then 20 when 'point_tour_3000' then 30 when 'point_tour_5000' then 40 end;
 if cost is null or p_request_id is null then raise exception 'Invalid exchange';end if;
 perform public.crown_point_lock(mid);
 select * into prev from public.crown_point_redemptions where member_id=mid and request_id=p_request_id;
 if found then
  if prev.kind<>p_kind then raise exception 'Request mismatch';end if;
  return jsonb_build_object('ok',true,'created',false,'reward_id',prev.reward_id,'points',prev.points);
 end if;
 perform public.crown_point_sync_visits(mid);
 select coalesce(array_agg(id),array[]::uuid[]) into picked from (
 select c.id from public.crown_point_credits c where c.member_id=mid and c.valid and c.redemption_id is null and c.expires_on>d
 order by c.expires_on,c.earned_at,c.id limit cost for update
 ) q;
 if cardinality(picked)<>cost then raise exception 'Insufficient points';end if;
 eid:=gen_random_uuid();
 insert into public.crown_reward_grants(member_id,kind,use_mode,source_type,source_key,earned_on,starts_on,expires_on)
 values(mid,p_kind,'single','point',eid::text,d,d,(d+interval '1 month')::date) returning id into rid;
 insert into public.crown_point_redemptions(id,member_id,request_id,kind,points,redeemed_on,reward_id)
 values(eid,mid,p_request_id,p_kind,cost,d,rid);
 update public.crown_point_credits set redemption_id=eid where id=any(picked) and member_id=mid;
 return jsonb_build_object('ok',true,'created',true,'reward_id',rid,'points',cost);
end $$;

revoke all on function public.crown_point_lock(uuid),public.crown_point_sync_visits(uuid),public.crown_point_gacha_credit(),public.crown_point_payload(uuid),public.crown_points_member(uuid),public.crown_points_staff(uuid),public.crown_point_exchange(uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.crown_points_member(uuid),public.crown_point_exchange(uuid,text,uuid) to anon,authenticated;
grant execute on function public.crown_points_staff(uuid) to authenticated;

-- Rating contracts stay compatible; gacha draws after the cutover never contribute to Rating.
CREATE OR REPLACE FUNCTION public.crown_poker_season_stats(p_member uuid, p_year integer)
 RETURNS TABLE(member_id uuid, enabled boolean, normal_rating integer, current_rating integer, peak_rating integer, normal_peak integer, games_played integer, wins integer, itm_count integer, current_rank text, peak_rank text, bonus integer, bonus_dates date[])
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
 p record; e record; v_games integer:=0; v_bonus integer:=0; v_base integer:=1500; v_peak integer:=1500; v_rank text; v_peak_rank text; v_dates date[]:=array[]::date[];
 v_tiers text[]:=array['BRONZE','SILVER','GOLD','PLATINUM','DIAMOND','CROWN'];
begin
 if p_year<2027 then
   select x.* into p from public.poker_rating_profiles x where x.member_id=p_member;
   return query select p_member,coalesce(p.enabled,true),coalesce(p.current_rating,1500),coalesce(p.current_rating,1500),coalesce(p.peak_rating,1500),coalesce(p.peak_rating,1500),coalesce(p.games_played,0),coalesce(p.wins,0),coalesce(p.itm_count,0),p.current_rank,p.peak_rank,0,v_dates;
   return;
 end if;
 select x.* into p from public.poker_rating_year_profiles x where x.member_id=p_member and x.season_year=p_year;
 for e in
   select d.business_date as day, 0 as kind, d.drawn_at as stamp, d.id as id, null::integer as after
   from public.daily_gacha_draws d where d.business_date<date '2027-01-01' and d.member_id=p_member and d.business_date>=make_date(p_year,1,1) and d.business_date<make_date(p_year+1,1,1)
   union all
   select t.event_date, 1, coalesce((t.event_date+t.start_time) at time zone 'Asia/Tokyo',r.created_at), r.id, r.rating_after
   from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id
   where r.member_id=p_member and t.event_date>=make_date(p_year,1,1) and t.event_date<make_date(p_year+1,1,1)
   order by day,kind,stamp,id
 loop
   if e.kind=0 then v_bonus:=v_bonus+1;v_dates:=array_append(v_dates,e.day);
   else v_games:=v_games+1;v_base:=e.after;end if;
   v_peak:=greatest(v_peak,v_base+v_bonus);
   if v_games>=5 then
     if v_rank is null then v_rank:=public.poker_rating_rank(v_base+v_bonus);
     else v_rank:=public.poker_rating_next_rank(v_rank,v_base+v_bonus);end if;
     if v_peak_rank is null or array_position(v_tiers,v_rank)>array_position(v_tiers,v_peak_rank) then v_peak_rank:=v_rank;end if;
   end if;
 end loop;
 return query select p_member,true,coalesce(p.current_rating,1500),coalesce(p.current_rating,1500)+v_bonus,v_peak,coalesce(p.peak_rating,1500),coalesce(p.games_played,0),coalesce(p.wins,0),coalesce(p.itm_count,0),v_rank,v_peak_rank,v_bonus,v_dates;
end $function$;

CREATE OR REPLACE FUNCTION public.crown_ring_season_stats(p_member uuid, p_year integer)
 RETURNS TABLE(normal_rating integer, current_rating integer, peak_rating integer, games_played integer, bonus integer)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
with events as (
 select r.play_date as day,1 as kind,r.created_at as stamp,r.id,public.crown_ring_delta(r.net_change) as normal_delta,0 as bonus_delta
 from public.ring_rating_results r where r.member_id=p_member and r.play_date>=make_date(p_year,1,1) and r.play_date<make_date(p_year+1,1,1)
 union all
 select d.business_date,0,min(d.drawn_at),null::uuid,0,1
 from public.daily_gacha_draws d where d.business_date<date '2027-01-01' and p_year>=2027 and d.member_id=p_member and d.business_date>=make_date(p_year,1,1) and d.business_date<make_date(p_year+1,1,1)
 group by d.business_date
), progress as (
 select *,1500+sum(normal_delta+bonus_delta) over(order by day,kind,stamp,id rows unbounded preceding) as running from events
)
select (1500+coalesce(sum(normal_delta),0))::int,(1500+coalesce(sum(normal_delta+bonus_delta),0))::int,greatest(1500,coalesce(max(running),1500))::int,count(*) filter(where kind=1)::int,coalesce(sum(bonus_delta),0)::int from progress
$function$;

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
 where d.business_date<date '2027-01-01' and p_format in ('tournament','ring') and d.business_date between p_week and least(p_week+6,p_as_of)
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

CREATE OR REPLACE FUNCTION public.crown_staff_month_rating_breakdown(p_month date)
 RETURNS TABLE(member_id uuid, delta integer, normal_delta integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not exists(select 1 from public.staff where auth_user_id=auth.uid() and active) then raise exception 'staff only';end if;
 if p_month is null or p_month<>date_trunc('month',p_month)::date or p_month<date '2027-01-01' then raise exception 'invalid month';end if;
 return query select q.member_id,sum(q.normal_delta+q.bonus)::int,sum(q.normal_delta)::int from (
 select r.member_id,r.rating_change normal_delta,0 bonus from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id where t.event_date>=p_month and t.event_date<(p_month+interval '1 month')::date
 union all select d.member_id,0,1 from public.daily_gacha_draws d where d.business_date<date '2027-01-01' and d.business_date>=p_month and d.business_date<(p_month+interval '1 month')::date
 ) q group by q.member_id;
end $function$;


CREATE OR REPLACE FUNCTION public.crown_staff_month_rating_deltas(p_month date)
 RETURNS TABLE(member_id uuid, delta integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
 begin
 if not exists(select 1 from public.staff where auth_user_id=auth.uid() and active) then raise exception 'staff only';end if;
 if p_month<>date_trunc('month',p_month)::date or p_month<date '2027-01-01' then raise exception 'invalid month';end if;
 return query
 select q.member_id,sum(q.delta)::integer from (
 select r.member_id,r.rating_change as delta from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id where t.event_date>=p_month and t.event_date<(p_month+interval '1 month')::date
 union all
 select d.member_id,1 from public.daily_gacha_draws d where d.business_date<date '2027-01-01' and d.business_date>=p_month and d.business_date<(p_month+interval '1 month')::date
 ) q group by q.member_id;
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
  union select d.business_date from public.daily_gacha_draws d where d.business_date<date '2027-01-01' and d.member_id=v_member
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
