-- CROWN Rating 2027: approved reward issuance and staff-confirmed redemption.
create table public.crown_reward_grants (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references public.members(id),
 kind text not null check(kind in ('stamp_gacha_1','stamp_gacha_2','stamp_voucher_3000','stamp_drink','stamp_voucher_5000','weekly_tour_half','weekly_tour_ticket','weekly_ring_5000','weekly_ring_3000')),
 use_mode text not null check(use_mode in ('single','daily','display')),
 source_type text not null check(source_type in ('stamp','weekly')),
 source_key text not null,
 stamp_card_no integer,
 stamp_milestone integer,
 week_start date,
 category text,
 awarded_place integer,
 award_slot integer not null default 1 check(award_slot>=1),
 earned_on date not null,
 starts_on date not null,
 expires_on date not null,
 issued_at timestamptz not null default now(),
 review_key text,
 reviewed_key text,
 reviewed_at timestamptz,
 reviewed_by uuid references public.staff(id),
 approval_pending boolean not null default false,
 revoked_at timestamptz,
 revoked_by uuid references public.staff(id),
 revoke_reason text,
 unique(member_id,source_type,source_key),
 check(starts_on>=date '2027-01-01' and expires_on>starts_on),
 check((source_type='stamp' and stamp_card_no is not null and stamp_milestone in (3,5,10,15,20) and week_start is null and category is null and awarded_place is null)
    or (source_type='weekly' and stamp_card_no is null and stamp_milestone is null and week_start>=date '2027-01-04' and category in ('tournament','ring') and awarded_place in (1,2))),
 check((kind='weekly_tour_half' and use_mode='display') or (kind in ('weekly_ring_5000','weekly_ring_3000') and use_mode='daily') or (kind not in ('weekly_tour_half','weekly_ring_5000','weekly_ring_3000') and use_mode='single'))
);
create index crown_reward_member_idx on public.crown_reward_grants(member_id,expires_on);
create index crown_reward_week_idx on public.crown_reward_grants(week_start,category) where source_type='weekly';
create table public.crown_reward_uses (
 id uuid primary key default gen_random_uuid(),
 reward_id uuid not null references public.crown_reward_grants(id),
 business_day date not null,
 use_mode text not null check(use_mode in ('single','daily')),
 status text not null default 'pending' check(status in ('pending','confirmed','rejected','cancelled')),
 requested_at timestamptz not null default now(),
 processed_at timestamptz,
 processed_by uuid references public.staff(id),
 note text
);
create unique index crown_reward_single_use on public.crown_reward_uses(reward_id) where use_mode='single' and status in ('pending','confirmed');
create unique index crown_reward_daily_use on public.crown_reward_uses(reward_id,business_day) where use_mode='daily' and status in ('pending','confirmed');
create index crown_reward_use_queue_idx on public.crown_reward_uses(status,requested_at);
alter table public.crown_reward_grants enable row level security;
alter table public.crown_reward_uses enable row level security;
revoke all on public.crown_reward_grants,public.crown_reward_uses from public,anon,authenticated;

create function public.crown_reward_stamp_sync(p_member uuid) returns void
language plpgsql set search_path='' as $$
begin
 if public.crown_stamp_business_date()<date '2027-01-01' then return; end if;
 -- A card number + milestone is a lifetime issuance key for the member, even after reflow.
 insert into public.crown_reward_grants(member_id,kind,use_mode,source_type,source_key,stamp_card_no,stamp_milestone,earned_on,starts_on,expires_on)
 select v.member_id,case v.stamp_no when 3 then 'stamp_gacha_1' when 5 then 'stamp_gacha_2' when 10 then 'stamp_voucher_3000' when 15 then 'stamp_drink' when 20 then 'stamp_voucher_5000' end,
 'single','stamp',v.card_no::text||':'||v.stamp_no::text,v.card_no,v.stamp_no,v.visit_day,v.visit_day,(v.visit_day+interval '1 month')::date
 from public.crown_stamp_visit_days v join public.crown_stamp_cards c on c.member_id=v.member_id and c.card_no=v.card_no and c.valid
 join public.members m on m.id=v.member_id and m.status='active'
 where v.member_id=p_member and v.valid and v.stamp_no in (3,5,10,15,20)
 on conflict(member_id,source_type,source_key) do nothing;
 update public.crown_reward_grants g set review_key=case
   when not exists(select 1 from public.crown_stamp_visit_days v where v.member_id=g.member_id and v.card_no=g.stamp_card_no and v.stamp_no=g.stamp_milestone and v.valid)
    then 'stamp:missing'
   when not exists(select 1 from public.crown_stamp_visit_days v where v.member_id=g.member_id and v.card_no=g.stamp_card_no and v.stamp_no=g.stamp_milestone and v.valid and v.visit_day=g.earned_on)
    then 'stamp:date:'||coalesce((select v.visit_day::text from public.crown_stamp_visit_days v where v.member_id=g.member_id and v.card_no=g.stamp_card_no and v.stamp_no=g.stamp_milestone and v.valid),'missing')
   else null end
 where g.member_id=p_member and g.source_type='stamp' and g.revoked_at is null;
end $$;

create function public.crown_reward_week_sync(p_period uuid) returns void
language plpgsql set search_path='' as $$
declare p public.crown_weekly_periods%rowtype; d date;
begin
 select * into p from public.crown_weekly_periods where id=p_period;
 if p.id is null then raise exception 'Unknown confirmed week'; end if;
 d:=((p.confirmed_at at time zone 'Asia/Tokyo')-interval '5 hours')::date;
 -- On first confirmation grants are immediately issued; correction-only new awards await admin review.
 with eligible as (
 select s.member_id,s.place,
 case when p.category='tournament' and s.place=1 then 'weekly_tour_half'
      when p.category='tournament' and s.place=2 then 'weekly_tour_ticket'
      when p.category='ring' and s.place=1 then 'weekly_ring_5000'
      else 'weekly_ring_3000' end as kind
 from public.crown_weekly_standings s where s.period_id=p.id and s.place in (1,2)
 ), expanded as (
 select e.*,n.slot from eligible e cross join lateral generate_series(1,case when e.kind='weekly_tour_ticket' then 2 else 1 end) n(slot)
 )
 insert into public.crown_reward_grants(member_id,kind,use_mode,source_type,source_key,week_start,category,awarded_place,award_slot,earned_on,starts_on,expires_on,approval_pending,review_key)
 select e.member_id,e.kind,case when e.kind='weekly_tour_half' then 'display' when e.kind='weekly_tour_ticket' then 'single' else 'daily' end,
 'weekly',p.week_start::text||':'||p.category||':'||e.place||':'||e.slot,p.week_start,p.category,e.place,e.slot,
 greatest(p.week_start+7,d),case when e.kind='weekly_tour_ticket' then greatest(p.week_start+7,d) else p.week_start+7 end,
 case when e.kind='weekly_tour_ticket' then (greatest(p.week_start+7,d)+interval '1 month')::date else p.week_start+14 end,
 p.revision>1,case when p.revision>1 then 'weekly:new:'||p.revision::text else null end
 from expanded e
 on conflict(member_id,source_type,source_key) do nothing;
 update public.crown_reward_grants g set review_key=case
   when not exists(select 1 from public.crown_weekly_standings s where s.period_id=p.id and s.member_id=g.member_id and s.place=g.awarded_place)
    then 'weekly:changed:'||p.revision::text
   when g.approval_pending then 'weekly:new:'||p.revision::text
   else null end
 where g.source_type='weekly' and g.week_start=p.week_start and g.category=p.category and g.revoked_at is null;
end $$;

create function public.crown_reward_status(p_reward public.crown_reward_grants,p_today date) returns text
language sql stable set search_path='' as $$
 select case when p_reward.revoked_at is not null then 'revoked'
 when p_reward.approval_pending then 'review'
 when p_today>=p_reward.expires_on then 'expired'
 when p_today<p_reward.starts_on then 'upcoming'
 when p_reward.use_mode='display' then 'display'
 when exists(select 1 from public.crown_reward_uses u where u.reward_id=p_reward.id and u.status='confirmed' and (p_reward.use_mode='single' or u.business_day=p_today)) then 'used'
 when exists(select 1 from public.crown_reward_uses u where u.reward_id=p_reward.id and u.status='pending' and (p_reward.use_mode='single' or u.business_day=p_today)) then 'pending'
 else 'available' end
$$;
create function public.crown_reward_member_id(p_token uuid) returns uuid
language sql stable set search_path='' as $$
 select m.id from public.members m where m.qr_token=p_token and m.status='active'
$$;
create function public.crown_rewards_member(p_qr_token uuid) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare mid uuid:=public.crown_reward_member_id(p_qr_token); d date:=public.crown_stamp_business_date(); items jsonb;
begin
 if mid is null then raise exception 'Member not found' using errcode='42501'; end if;
 if d<date '2027-01-01' then return jsonb_build_object('enabled',false,'items','[]'::jsonb); end if;
 perform public.crown_stamp_sync(mid);
 select coalesce(jsonb_agg(jsonb_build_object('id',g.id,'kind',g.kind,'use_mode',g.use_mode,'source_type',g.source_type,'stamp_milestone',g.stamp_milestone,'week_start',g.week_start,'starts_on',g.starts_on,'valid_through',g.expires_on-1,'earned_on',g.earned_on,'status',public.crown_reward_status(g,d),'used_days',(select coalesce(jsonb_agg(u.business_day order by u.business_day),'[]'::jsonb) from public.crown_reward_uses u where u.reward_id=g.id and u.status='confirmed')) order by g.expires_on,g.issued_at,g.id),'[]'::jsonb)
 into items from public.crown_reward_grants g
 where g.member_id=mid and g.revoked_at is null and not g.approval_pending and g.starts_on<=d and g.expires_on>d;
 return jsonb_build_object('enabled',true,'business_date',d,'items',items);
end $$;
create function public.crown_reward_request(p_qr_token uuid,p_reward_id uuid) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare mid uuid:=public.crown_reward_member_id(p_qr_token); g public.crown_reward_grants%rowtype; u public.crown_reward_uses%rowtype; d date:=public.crown_stamp_business_date(); st text;
begin
 if mid is null then raise exception 'Member not found' using errcode='42501'; end if;
 select * into g from public.crown_reward_grants where id=p_reward_id and member_id=mid for update;
 if g.id is null then raise exception 'Reward not found' using errcode='42501'; end if;
 st:=public.crown_reward_status(g,d);
 if st='pending' then
  select * into u from public.crown_reward_uses where reward_id=g.id and status='pending' and (g.use_mode='single' or business_day=d);
  return jsonb_build_object('status','pending','request_id',u.id,'created',false);
 end if;
 if st<>'available' then raise exception 'Reward not available'; end if;
 insert into public.crown_reward_uses(reward_id,business_day,use_mode) values(g.id,d,g.use_mode) returning * into u;
 return jsonb_build_object('status','pending','request_id',u.id,'created',true);
end $$;
create function public.crown_rewards_staff(p_member_id uuid default null,p_filter text default 'pending',p_search text default '') returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare d date:=public.crown_stamp_business_date(); items jsonb; staff_id uuid:=public.crown_weekly_staff_id(false);
begin
 if staff_id is null then raise exception 'Staff only' using errcode='42501'; end if;
 if p_filter is null or p_filter not in ('pending','review','all') then raise exception 'Invalid filter';end if;
 if p_member_id is not null then perform public.crown_stamp_sync(p_member_id); end if;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.issued_at desc,q.id),'[]'::jsonb) into items from (
 select g.id,g.member_id,coalesce(nullif(m.display_name,''),nullif(m.nickname,''),'会員') as member_name,m.member_number,g.kind,g.use_mode,g.source_type,g.stamp_card_no,g.stamp_milestone,g.week_start,g.category,g.awarded_place,g.earned_on,g.starts_on,g.expires_on-1 as valid_through,g.issued_at,public.crown_reward_status(g,d) as status,
 ((g.review_key is not null and g.review_key is distinct from g.reviewed_key) or g.approval_pending) and g.revoked_at is null as needs_review,g.approval_pending,g.review_key,g.revoked_at,g.revoke_reason,g.reviewed_at,
 (select coalesce(jsonb_agg(jsonb_build_object('id',u.id,'status',u.status,'business_day',u.business_day,'requested_at',u.requested_at,'processed_at',u.processed_at,'processed_by',u.processed_by,'note',u.note,'can_confirm',u.status='pending' and g.revoked_at is null and not g.approval_pending and m.status='active' and d>=g.starts_on and d<g.expires_on and (g.use_mode='single' or u.business_day=d)) order by u.requested_at desc),'[]'::jsonb) from public.crown_reward_uses u where u.reward_id=g.id) as uses
 from public.crown_reward_grants g join public.members m on m.id=g.member_id
 where (p_member_id is null or g.member_id=p_member_id)
 and (coalesce(p_search,'')='' or position(lower(left(p_search,100)) in lower(coalesce(m.display_name,'')||' '||m.nickname||' '||m.member_number))>0)
 and (p_filter='all' or (p_filter='review' and g.revoked_at is null and ((g.review_key is not null and g.review_key is distinct from g.reviewed_key) or g.approval_pending))
 or (p_filter='pending' and exists(select 1 from public.crown_reward_uses u where u.reward_id=g.id and u.status='pending')))
 order by g.issued_at desc,g.id limit 300
 ) q;
 return jsonb_build_object('enabled',d>=date '2027-01-01','business_date',d,'can_review',public.crown_weekly_staff_id(true) is not null,'items',items);
end $$;
create function public.crown_reward_staff_use(p_request_id uuid,p_confirm boolean) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare staff_id uuid:=public.crown_weekly_staff_id(false); g public.crown_reward_grants%rowtype; u public.crown_reward_uses%rowtype; d date:=public.crown_stamp_business_date();
begin
 if staff_id is null then raise exception 'Staff only' using errcode='42501'; end if;
 if p_confirm is null then raise exception 'Invalid action';end if;
 select g0.* into g from public.crown_reward_grants g0 join public.crown_reward_uses u0 on u0.reward_id=g0.id where u0.id=p_request_id for update of g0;
 if g.id is null then raise exception 'Request not found';end if;
 select * into u from public.crown_reward_uses where id=p_request_id for update;
 if u.status<>'pending' then return jsonb_build_object('status',u.status,'changed',false);end if;
 if p_confirm and (g.revoked_at is not null or g.approval_pending or d<g.starts_on or d>=g.expires_on or (g.use_mode='daily' and u.business_day<>d) or not exists(select 1 from public.members m where m.id=g.member_id and m.status='active')) then
 raise exception 'Reward is no longer available';end if;
 update public.crown_reward_uses set status=case when p_confirm then 'confirmed' else 'rejected' end,processed_at=now(),processed_by=staff_id,
 note=case when p_confirm and g.use_mode='daily' then 'Staff confirmed at least 1 hour; manual CC provision' when p_confirm then 'Staff confirmed use' else 'Staff rejected request' end where id=u.id;
 return jsonb_build_object('status',case when p_confirm then 'confirmed' else 'rejected' end,'changed',true,'kind',g.kind);
end $$;
create function public.crown_reward_admin_review(p_reward_id uuid,p_keep boolean,p_reason text default '') returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare staff_id uuid:=public.crown_weekly_staff_id(true);g public.crown_reward_grants%rowtype;
begin
 if staff_id is null then raise exception 'Admin only' using errcode='42501';end if;
 if p_keep is null then raise exception 'Invalid action';end if;
 select * into g from public.crown_reward_grants where id=p_reward_id for update;
 if g.id is null then raise exception 'Reward not found';end if;
 if g.revoked_at is not null then return jsonb_build_object('status','revoked','changed',false);end if;
 if not (g.approval_pending or (g.review_key is not null and g.review_key is distinct from g.reviewed_key)) then raise exception 'No review required';end if;
 if p_keep then
  update public.crown_reward_grants set approval_pending=false,reviewed_key=g.review_key,reviewed_at=now(),reviewed_by=staff_id where id=g.id;
 else
  if length(trim(coalesce(p_reason,'')))=0 then raise exception 'Reason required';end if;
  if g.use_mode='single' and exists(select 1 from public.crown_reward_uses u where u.reward_id=g.id and u.status='confirmed') then raise exception 'Used reward cannot be revoked';end if;
  update public.crown_reward_grants set revoked_at=now(),revoked_by=staff_id,revoke_reason=left(trim(p_reason),500),reviewed_key=g.review_key,reviewed_at=now(),reviewed_by=staff_id where id=g.id;
  update public.crown_reward_uses set status='cancelled',processed_at=now(),processed_by=staff_id,note='Reward revoked by admin' where reward_id=g.id and status='pending';
 end if;
 return jsonb_build_object('status',case when p_keep then 'kept' else 'revoked' end,'changed',true);
end $$;
revoke all on function public.crown_reward_stamp_sync(uuid),public.crown_reward_week_sync(uuid),public.crown_reward_status(public.crown_reward_grants,date),public.crown_reward_member_id(uuid),public.crown_rewards_member(uuid),public.crown_reward_request(uuid,uuid),public.crown_rewards_staff(uuid,text,text),public.crown_reward_staff_use(uuid,boolean),public.crown_reward_admin_review(uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.crown_rewards_member(uuid),public.crown_reward_request(uuid,uuid) to anon,authenticated;
grant execute on function public.crown_rewards_staff(uuid,text,text),public.crown_reward_staff_use(uuid,boolean),public.crown_reward_admin_review(uuid,boolean,text) to authenticated;

create or replace function public.crown_stamp_sync(p_member uuid) returns void
 language plpgsql security definer set search_path=public,pg_catalog as $$
declare
 v_today date:=public.crown_stamp_business_date(); v_dates date[];
begin
 if v_today<date '2027-01-01' or p_member is null then return;end if;
 if not exists(select 1 from public.members m where m.id=p_member) then return;end if;
 perform pg_advisory_xact_lock(9272027,1);
 select coalesce(array_agg(q.day order by q.day),array[]::date[]) into v_dates from (
   select t.event_date as day from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id
   where r.member_id=p_member and t.event_date between date '2027-01-01' and v_today
   union
   select r.play_date from public.ring_rating_results r where r.member_id=p_member and r.play_date between date '2027-01-01' and v_today
 ) q;
 -- Invalidate outdated positions first so the partial unique constraint cannot collide on reflow.
 update public.crown_stamp_visit_days v set valid=false,updated_at=now()
 where v.member_id=p_member and v.valid and not exists(
 select 1 from public.crown_stamp_plan(v_dates) p where p.visit_day=v.visit_day and p.card_no=v.card_no and p.stamp_no=v.stamp_no);
 update public.crown_stamp_cards c set valid=false,updated_at=now()
 where c.member_id=p_member and c.valid and not exists(select 1 from public.crown_stamp_plan(v_dates) p where p.card_no=c.card_no);
 insert into public.crown_stamp_cards(member_id,card_no,first_visit,expires_on,stamp_count,completed_on,valid)
 select p_member,p.card_no,p.first_visit,p.expires_on,count(*)::integer,max(p.visit_day) filter(where p.stamp_no=20),true
 from public.crown_stamp_plan(v_dates) p group by p.card_no,p.first_visit,p.expires_on
 on conflict(member_id,card_no) do update set first_visit=excluded.first_visit,expires_on=excluded.expires_on,stamp_count=excluded.stamp_count,completed_on=excluded.completed_on,valid=true,updated_at=now()
 where (crown_stamp_cards.first_visit,crown_stamp_cards.expires_on,crown_stamp_cards.stamp_count,crown_stamp_cards.completed_on,crown_stamp_cards.valid)
 is distinct from (excluded.first_visit,excluded.expires_on,excluded.stamp_count,excluded.completed_on,true);
 insert into public.crown_stamp_visit_days(member_id,visit_day,card_no,stamp_no,valid)
 select p_member,p.visit_day,p.card_no,p.stamp_no,true from public.crown_stamp_plan(v_dates) p
 on conflict(member_id,visit_day) do update set card_no=excluded.card_no,stamp_no=excluded.stamp_no,valid=true,updated_at=now()
 where (crown_stamp_visit_days.card_no,crown_stamp_visit_days.stamp_no,crown_stamp_visit_days.valid) is distinct from (excluded.card_no,excluded.stamp_no,true);
 perform public.crown_reward_stamp_sync(p_member);
end $$;

create or replace function public.crown_stamp_payload(p_member uuid) returns jsonb
 language plpgsql security invoker set search_path=public,pg_catalog as $$
declare
 v_today date:=public.crown_stamp_business_date(); v_card record; v_current jsonb; v_history jsonb; v_next integer;
begin
 if v_today<date '2027-01-01' then return jsonb_build_object('enabled',false);end if;
 perform public.crown_stamp_sync(p_member);
 select c.* into v_card from public.crown_stamp_cards c where c.member_id=p_member and c.valid order by c.card_no desc limit 1;
 if found and v_card.stamp_count<20 and v_today<v_card.expires_on then
   select jsonb_build_object('card_no',v_card.card_no,'stamp_count',v_card.stamp_count,'first_visit',v_card.first_visit,'valid_through',v_card.expires_on-1,'visit_days',coalesce(jsonb_agg(v.visit_day order by v.stamp_no),'[]'::jsonb))
   into v_current from public.crown_stamp_visit_days v where v.member_id=p_member and v.card_no=v_card.card_no and v.valid;
 else
   select coalesce(max(c.card_no),0)+1 into v_next from public.crown_stamp_cards c where c.member_id=p_member and c.valid;
   v_current:=jsonb_build_object('card_no',v_next,'stamp_count',0,'first_visit',null,'valid_through',null,'visit_days','[]'::jsonb);
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('card_no',c.card_no,'first_visit',c.first_visit,'valid_through',c.expires_on-1,'stamp_count',c.stamp_count,'completed_on',c.completed_on,'status',case when c.stamp_count=20 then 'completed' else 'expired' end) order by c.card_no desc),'[]'::jsonb)
 into v_history from public.crown_stamp_cards c
 where c.member_id=p_member and c.valid and (c.stamp_count=20 or v_today>=c.expires_on);
 return jsonb_build_object('enabled',true,'business_date',v_today,'current',v_current,'history',v_history,'rewards_enabled',true);
end $$;

create or replace function public.crown_weekly_confirm(p_week date,p_format text,p_reconfirm boolean default false)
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
 perform public.crown_reward_week_sync(new_id);
 return public.crown_weekly_staff_board(p_week,p_format);
end $$;

