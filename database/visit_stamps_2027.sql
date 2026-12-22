-- CROWN Rating: visit stamp card (calendar-month expiry, one business day per stamp)
-- Approved by owner on 2026-12-23. No prize issuance in this migration.
create table public.crown_stamp_cards (
 member_id uuid not null references public.members(id) on delete restrict,
 card_no integer not null check (card_no>0),
 first_visit date not null check(first_visit>=date '2027-01-01'),
 expires_on date not null,
 stamp_count integer not null check(stamp_count between 1 and 20),
 completed_on date,
 valid boolean not null default true,
 updated_at timestamptz not null default now(),
 primary key(member_id,card_no),
 check(expires_on>first_visit),
 check((stamp_count=20 and completed_on is not null) or (stamp_count<20 and completed_on is null))
);
create table public.crown_stamp_visit_days (
 member_id uuid not null,
 visit_day date not null check(visit_day>=date '2027-01-01'),
 card_no integer not null,
 stamp_no integer not null check(stamp_no between 1 and 20),
 valid boolean not null default true,
 updated_at timestamptz not null default now(),
 primary key(member_id,visit_day),
 foreign key(member_id,card_no) references public.crown_stamp_cards(member_id,card_no) on delete restrict
);
create unique index crown_stamp_valid_card_position on public.crown_stamp_visit_days(member_id,card_no,stamp_no) where valid;
alter table public.crown_stamp_cards enable row level security;
alter table public.crown_stamp_visit_days enable row level security;
revoke all on public.crown_stamp_cards,public.crown_stamp_visit_days from public,anon,authenticated;

create function public.crown_stamp_business_date() returns date
 language sql stable set search_path=pg_catalog as $$
 select ((now() at time zone 'Asia/Tokyo')-interval '5 hours')::date
$$;
revoke all on function public.crown_stamp_business_date() from public,anon,authenticated;

create function public.crown_stamp_plan(p_dates date[])
 returns table(visit_day date,card_no integer,stamp_no integer,first_visit date,expires_on date)
 language sql immutable set search_path=pg_catalog as $$
with recursive ordered as (
 select d as visit_day,row_number() over(order by d) as rn from (select distinct x as d from unnest(coalesce(p_dates,array[]::date[])) x where x is not null and x>=date '2027-01-01') q
), walk as (
 select o.rn,o.visit_day,1::integer as card_no,1::integer as stamp_no,o.visit_day as first_visit,(o.visit_day+interval '2 months')::date as expires_on
 from ordered o where o.rn=1
 union all
 select o.rn,o.visit_day,
 case when w.stamp_no=20 or o.visit_day>=w.expires_on then w.card_no+1 else w.card_no end,
 case when w.stamp_no=20 or o.visit_day>=w.expires_on then 1 else w.stamp_no+1 end,
 case when w.stamp_no=20 or o.visit_day>=w.expires_on then o.visit_day else w.first_visit end,
 case when w.stamp_no=20 or o.visit_day>=w.expires_on then (o.visit_day+interval '2 months')::date else w.expires_on end
 from walk w join ordered o on o.rn=w.rn+1
)
select w.visit_day,w.card_no,w.stamp_no,w.first_visit,w.expires_on from walk w order by w.rn
$$;
revoke all on function public.crown_stamp_plan(date[]) from public,anon,authenticated;

-- Called only from checked RPCs/triggers. Treat source results as authoritative; reflow unissued
-- milestones after edits. Retain invalidated derived records, never delete existing play history.
create function public.crown_stamp_sync(p_member uuid) returns void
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
end $$;
revoke all on function public.crown_stamp_sync(uuid) from public,anon,authenticated;

create function public.crown_stamp_payload(p_member uuid) returns jsonb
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
 return jsonb_build_object('enabled',true,'business_date',v_today,'current',v_current,'history',v_history,'rewards_enabled',false);
end $$;
revoke all on function public.crown_stamp_payload(uuid) from public,anon,authenticated;

create function public.crown_stamp_member(p_qr_token uuid) returns jsonb
 language plpgsql security definer set search_path=public,pg_catalog as $$
declare v_member uuid;
begin
 select m.id into v_member from public.members m where m.qr_token=p_qr_token and m.status='active';
 if v_member is null then raise exception '会員情報を確認できません';end if;
 return public.crown_stamp_payload(v_member);
end $$;
revoke all on function public.crown_stamp_member(uuid) from public,anon,authenticated;
grant execute on function public.crown_stamp_member(uuid) to anon,authenticated;

create function public.crown_stamp_staff(p_member_id uuid) returns jsonb
 language plpgsql security definer set search_path=public,pg_catalog as $$
begin
 if not exists(select 1 from public.staff s where s.auth_user_id=auth.uid() and s.active) then raise exception 'staff only';end if;
 if not exists(select 1 from public.members m where m.id=p_member_id) then raise exception 'member not found';end if;
 return public.crown_stamp_payload(p_member_id);
end $$;
revoke all on function public.crown_stamp_staff(uuid) from public,anon,authenticated;
grant execute on function public.crown_stamp_staff(uuid) to authenticated;

-- Deferred triggers read the final state after a result edit/delete-and-reinsert transaction.
-- Pure rating/pure net changes never cause a stamp resync.
create function public.crown_stamp_result_changed() returns trigger
 language plpgsql security definer set search_path=public,pg_catalog as $$
begin
 if public.crown_stamp_business_date()<date '2027-01-01' then return null;end if;
 if tg_op='DELETE' then perform public.crown_stamp_sync(old.member_id);
 elsif tg_op='INSERT' then perform public.crown_stamp_sync(new.member_id);
 else
   if old.member_id is distinct from new.member_id then
     -- Reconcile both affected members on correction.
     if old.member_id<new.member_id then perform public.crown_stamp_sync(old.member_id);perform public.crown_stamp_sync(new.member_id);
     else perform public.crown_stamp_sync(new.member_id);perform public.crown_stamp_sync(old.member_id);end if;
   else perform public.crown_stamp_sync(new.member_id);end if;
 end if;
 return null;
end $$;
revoke all on function public.crown_stamp_result_changed() from public,anon,authenticated;
create constraint trigger crown_stamp_tour_insert_delete after insert or delete on public.poker_rating_results deferrable initially deferred for each row execute function public.crown_stamp_result_changed();
create constraint trigger crown_stamp_tour_update after update of member_id,tournament_id on public.poker_rating_results deferrable initially deferred for each row execute function public.crown_stamp_result_changed();
create constraint trigger crown_stamp_ring_insert_delete after insert or delete on public.ring_rating_results deferrable initially deferred for each row execute function public.crown_stamp_result_changed();
create constraint trigger crown_stamp_ring_update after update of member_id,play_date on public.ring_rating_results deferrable initially deferred for each row execute function public.crown_stamp_result_changed();

create function public.crown_stamp_tournament_date_changed() returns trigger
 language plpgsql security definer set search_path=public,pg_catalog as $$
declare v_member uuid;
begin
 if old.event_date is not distinct from new.event_date or public.crown_stamp_business_date()<date '2027-01-01' then return null;end if;
 for v_member in select distinct r.member_id from public.poker_rating_results r where r.tournament_id=new.id order by r.member_id loop
   perform public.crown_stamp_sync(v_member);
 end loop;
 return null;
end $$;
revoke all on function public.crown_stamp_tournament_date_changed() from public,anon,authenticated;
create constraint trigger crown_stamp_tour_date_update after update of event_date on public.tournaments deferrable initially deferred for each row execute function public.crown_stamp_tournament_date_changed();
