-- CROWN Rating 2027: weekly boards, no reward issuance.
create table public.crown_weekly_periods (
 id uuid primary key default gen_random_uuid(),
 week_start date not null check (week_start >= date '2027-01-04' and extract(isodow from week_start)=1),
 category text not null check (category in ('tournament','ring')),
 revision integer not null check(revision>=1),
 confirmed_at timestamptz not null default now(),
 confirmed_by uuid not null references public.staff(id),
 unique(week_start,category,revision)
);
create table public.crown_weekly_standings (
 period_id uuid not null references public.crown_weekly_periods(id),
 member_id uuid not null references public.members(id),
 place integer not null check(place>=1),
 display_name text not null,
 delta bigint not null,
 normal_delta bigint not null,
 gacha_bonus bigint not null check(gacha_bonus>=0),
 play_count bigint not null check(play_count>=1),
 average_rank numeric,
 ring_net bigint,
 primary key(period_id,member_id)
);
create index crown_weekly_standings_member_idx on public.crown_weekly_standings(member_id);
alter table public.crown_weekly_periods enable row level security;
alter table public.crown_weekly_standings enable row level security;
revoke all on public.crown_weekly_periods,public.crown_weekly_standings from public,anon,authenticated;

create function public.crown_weekly_business_date() returns date
language sql stable set search_path='' as $$
 select ((now() at time zone 'Asia/Tokyo')-interval '5 hours')::date
$$;

create function public.crown_weekly_calc(p_week date,p_format text,p_as_of date)
returns table(member_id uuid,place integer,display_name text,delta bigint,normal_delta bigint,gacha_bonus bigint,play_count bigint,average_rank numeric,ring_net bigint)
language sql stable set search_path='' as $$
with tour as (
 select r.member_id, sum(r.rating_change)::bigint as normal_delta,count(*) as play_count,avg(r.finish_rank) as average_rank
 from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id
 where p_format='tournament' and t.event_date between p_week and least(p_week+6,p_as_of)
 group by r.member_id
), gacha as (
 select d.member_id,count(distinct d.business_date) as bonus
 from public.daily_gacha_draws d
 where p_format='tournament' and d.business_date between p_week and least(p_week+6,p_as_of)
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
 select r.member_id,r.normal_delta,0::bigint,r.play_count,null::numeric,r.ring_net from ring r
)
select s.member_id,(rank() over(order by s.normal_delta+s.gacha_bonus desc,s.average_rank asc nulls last,s.ring_net desc nulls last))::integer,
 coalesce(nullif(m.nickname,''),nullif(m.display_name,''),'PLAYER'),s.normal_delta+s.gacha_bonus,s.normal_delta,s.gacha_bonus,s.play_count,s.average_rank,s.ring_net
 from scores s join public.members m on m.id=s.member_id where m.status='active'
$$;

create function public.crown_weekly_staff_id(p_admin boolean default false) returns uuid
language sql stable security definer set search_path='' as $$
 select s.id from public.staff s where s.auth_user_id=auth.uid() and s.active and (not p_admin or s.role='admin') order by s.id limit 1
$$;

create function public.crown_weekly_data(p_week date,p_format text,p_staff boolean)
returns jsonb language plpgsql stable set search_path='' as $$
declare d date:=public.crown_weekly_business_date(); snapshot public.crown_weekly_periods%rowtype;
 live_rows jsonb; frozen_rows jsonb; rows_json jsonb; review boolean:=false;
begin
 if p_week is null or p_format is null or p_format not in ('tournament','ring') or p_week<date '2027-01-04' or extract(isodow from p_week)<>1 then
  raise exception 'Invalid weekly period or category';
 end if;
 if d<p_week then
  return jsonb_build_object('status','upcoming','week_start',p_week,'week_end',p_week+6,'reward_start',p_week+7,'reward_end',p_week+13,'rows','[]'::jsonb);
 end if;
 select * into snapshot from public.crown_weekly_periods where week_start=p_week and category=p_format order by revision desc limit 1;
 if snapshot.id is null or p_staff then
  select coalesce(jsonb_agg(to_jsonb(c) order by c.place,c.member_id),'[]'::jsonb) into live_rows
  from public.crown_weekly_calc(p_week,p_format,d) c;
 end if;
 if snapshot.id is not null then
  select coalesce(jsonb_agg(to_jsonb(s)-'period_id' order by s.place,s.member_id),'[]'::jsonb) into frozen_rows
  from public.crown_weekly_standings s where s.period_id=snapshot.id;
  if p_staff then
   select exists(
    (select value-'display_name' from jsonb_array_elements(live_rows)
      except select value-'display_name' from jsonb_array_elements(frozen_rows))
    union all
    (select value-'display_name' from jsonb_array_elements(frozen_rows)
      except select value-'display_name' from jsonb_array_elements(live_rows))
   ) into review;
  end if;
 end if;
 rows_json:=coalesce(frozen_rows,live_rows,'[]'::jsonb);
 if not p_staff then
  select coalesce(jsonb_agg(value-'member_id'-'ring_net'-'average_rank' order by ordinality),'[]'::jsonb) into rows_json
  from jsonb_array_elements(rows_json) with ordinality;
 end if;
 return jsonb_build_object('status',case when snapshot.id is not null then 'confirmed' when d>=p_week+7 then 'awaiting_confirmation' else 'collecting' end,
 'week_start',p_week,'week_end',p_week+6,'reward_start',p_week+7,'reward_end',p_week+13,
 'revision',snapshot.revision,'confirmed_at',snapshot.confirmed_at,'rows',rows_json,
 'needs_review',review,'live_rows',case when p_staff and review then live_rows else null end,
 'can_reconfirm',case when p_staff then public.crown_weekly_staff_id(true) is not null else false end);
end $$;

create function public.crown_weekly_board(p_week date,p_format text)
returns jsonb language sql stable security definer set search_path='' as $$
 select public.crown_weekly_data(p_week,p_format,false)
$$;

create function public.crown_weekly_staff_board(p_week date,p_format text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if public.crown_weekly_staff_id(false) is null then raise exception 'Staff only' using errcode='42501'; end if;
 return public.crown_weekly_data(p_week,p_format,true);
end $$;

create function public.crown_weekly_confirm(p_week date,p_format text,p_reconfirm boolean default false)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare staff_id uuid; previous_revision integer; new_id uuid; board jsonb; d date:=public.crown_weekly_business_date();
begin
 staff_id:=public.crown_weekly_staff_id(coalesce(p_reconfirm,false));
 if staff_id is null then raise exception 'Staff or admin permission required' using errcode='42501'; end if;
 if p_week is null or p_format is null or p_format not in ('tournament','ring') or p_week<date '2027-01-04' or extract(isodow from p_week)<>1 then raise exception 'Invalid weekly period or category'; end if;
 if d<p_week+7 then raise exception 'Week is not closed'; end if;
 perform pg_advisory_xact_lock(hashtextextended('crown_weekly:'||p_week::text||':'||p_format,0));
 select max(revision) into previous_revision from public.crown_weekly_periods where week_start=p_week and category=p_format;
 if previous_revision is not null then
  if not coalesce(p_reconfirm,false) then return public.crown_weekly_staff_board(p_week,p_format); end if;
  board:=public.crown_weekly_data(p_week,p_format,true);
  if not (board->>'needs_review')::boolean then return board; end if;
 elsif coalesce(p_reconfirm,false) then
  raise exception 'No confirmed revision';
 end if;
 insert into public.crown_weekly_periods(week_start,category,revision,confirmed_by) values(p_week,p_format,coalesce(previous_revision,0)+1,staff_id) returning id into new_id;
 insert into public.crown_weekly_standings(period_id,member_id,place,display_name,delta,normal_delta,gacha_bonus,play_count,average_rank,ring_net)
 select new_id,c.member_id,c.place,c.display_name,c.delta,c.normal_delta,c.gacha_bonus,c.play_count,c.average_rank,c.ring_net from public.crown_weekly_calc(p_week,p_format,d) c;
 return public.crown_weekly_staff_board(p_week,p_format);
end $$;

revoke all on function public.crown_weekly_business_date(),public.crown_weekly_calc(date,text,date),public.crown_weekly_staff_id(boolean),public.crown_weekly_data(date,text,boolean),public.crown_weekly_board(date,text),public.crown_weekly_staff_board(date,text),public.crown_weekly_confirm(date,text,boolean) from public,anon,authenticated;
grant execute on function public.crown_weekly_board(date,text) to anon,authenticated;
grant execute on function public.crown_weekly_staff_board(date,text),public.crown_weekly_confirm(date,text,boolean) to authenticated;
