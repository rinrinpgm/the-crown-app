-- Run ONLY before the programme starts, after applying loyalty_points_2027.sql.
-- In a transaction with a rollback; never run fixtures against a live 2027 programme.
begin;
do $$ begin
 if public.crown_stamp_business_date()>=date '2027-01-01' or exists(select 1 from public.crown_point_credits) or exists(select 1 from public.crown_point_redemptions) then raise exception 'Test requires empty pre-launch points tables';end if;
end $$;
-- Execute only inside a transaction after the migration; rollback mandatory.
do $$
declare mid uuid; tok uuid; d jsonb;
begin
 select id,qr_token into mid,tok from public.members where status='active' order by id limit 1;
 d:=public.crown_points_member(tok);
 if public.crown_stamp_business_date()<date '2027-01-01' and (d->>'enabled')::boolean then raise exception 'prelaunch failed';end if;
 begin perform public.crown_points_member(gen_random_uuid());raise exception 'invalid token accepted';exception when insufficient_privilege then null;end;
end $$;
-- Only this test transaction sees a future clock.
create or replace function public.crown_stamp_business_date() returns date
language sql stable set search_path=pg_catalog as $$select date '2027-02-01'$$;
do $$
declare mid uuid;tok uuid; p record; d jsonb; x jsonb; req uuid:=gen_random_uuid(); rid uuid; exp_count int;
begin
 select id,qr_token into mid,tok from public.members where status='active' order by id limit 1;
 select id,name into p from public.daily_gacha_prizes where active order by id limit 1;
 -- Real gacha INSERT trigger, same-day duplicate conflict, no annual bonus.
 insert into public.daily_gacha_draws(member_id,business_date,prize_id,prize_name,expires_at)
 values(mid,date '2027-02-01',p.id,p.name,timestamptz '2027-02-02 05:00+09') on conflict do nothing;
 insert into public.daily_gacha_draws(member_id,business_date,prize_id,prize_name,expires_at)
 values(mid,date '2027-02-01',p.id,p.name,timestamptz '2027-02-02 05:00+09') on conflict do nothing;
 if (select count(*) from public.crown_point_credits where member_id=mid and source_type='gacha')<>1 then raise exception 'gacha duplicate';end if;
 if (select bonus from public.crown_poker_season_stats(mid,2027))<>0 or (select bonus from public.crown_ring_season_stats(mid,2027))<>0 then raise exception 'rating boost';end if;
 -- Genuine ring record in this rolled-back transaction; two syncs both count as one visit.
 insert into public.ring_rating_results(member_id,play_date,net_change) values(mid,date '2027-02-01',10000) returning id into rid;
 perform public.crown_point_sync_visits(mid);perform public.crown_point_sync_visits(mid);
 if (select count(*) from public.crown_point_credits where member_id=mid and source_type='visit')<>1 then raise exception 'visit duplicate';end if;
 d:=public.crown_points_member(tok);
 if (d->>'balance')::int<>2 then raise exception 'two sources failed: %',d->>'balance';end if;
 -- One expired credit; 19 older active credits; 2 recent credits.
 insert into public.crown_point_credits(member_id,source_type,source_day,earned_on,expires_on)
 select mid,'gacha',day::date,day::date,(day+interval '1 month')::date from generate_series(date '2027-01-01',date '2027-01-20',interval '1 day') day;
 d:=public.crown_points_member(tok);
 if (d->>'balance')::int<>21 then raise exception 'expiry calculation failed';end if;
 begin perform public.crown_point_exchange(tok,'point_tour_5000',gen_random_uuid());raise exception 'insufficient accepted';exception when raise_exception then if sqlerrm<>'Insufficient points' then raise;end if;end;
 x:=public.crown_point_exchange(tok,'point_drink_ticket',req);
 if not (x->>'created')::boolean then raise exception 'redemption failed';end if;
 x:=public.crown_point_exchange(tok,'point_drink_ticket',req);
 if (x->>'created')::boolean then raise exception 'idempotency failed';end if;
 if (select count(*) from public.crown_reward_grants where member_id=mid and source_type='point')<>1 then raise exception 'double ticket';end if;
 if (select count(*) from public.crown_point_credits where member_id=mid and redemption_id is not null and expires_on between date '2027-02-02' and date '2027-02-11')<>10 then raise exception 'expiry FIFO failed';end if;
 if (select count(*) from public.crown_point_credits where member_id=mid and redemption_id is not null and expires_on<=date '2027-02-01')<>0 then raise exception 'expired spent';end if;
 if (select (public.crown_points_member(tok)->>'balance')::int)<>11 then raise exception 'remaining balance wrong';end if;
 if (select expires_on from public.crown_reward_grants where id=(x->>'reward_id')::uuid)<>date '2027-03-01' then raise exception 'reward expiry';end if;
 -- A removed unspent visit is debited, not deleted.
 delete from public.ring_rating_results where id=rid;perform public.crown_point_sync_visits(mid);
 if (select (public.crown_points_member(tok)->>'balance')::int)<>10 then raise exception 'visit correction failed';end if;
 if exists(select 1 from public.crown_reward_grants where source_type='stamp') then raise exception 'legacy reward issued';end if;
 if has_table_privilege('anon','public.crown_point_credits','select') or has_table_privilege('authenticated','public.crown_point_redemptions','insert') or has_function_privilege('anon','public.crown_point_payload(uuid)','execute') or has_function_privilege('anon','public.crown_points_staff(uuid)','execute') then raise exception 'access rights failure';end if;
 if not has_function_privilege('anon','public.crown_point_exchange(uuid,text,uuid)','execute') then raise exception 'member RPC missing';end if;
end $$;
do $$
declare mid uuid; tok uuid; p record; tier record; i integer:=0; x jsonb; rid uuid; r1 jsonb; r2 jsonb; days int; test_day date;
begin
 select id,name into p from public.daily_gacha_prizes where active order by id limit 1;
 for tier in select * from (values('point_unlimited_drink',20),('point_tour_3000',30),('point_tour_5000',40)) t(kind,points) loop
  i:=i+1;
  select id,qr_token into mid,tok from public.members where status='active' order by id offset i limit 1;
  days:=tier.points/2;
  for j in 0..days-1 loop
   test_day:=date '2027-01-04'+j;
   insert into public.daily_gacha_draws(member_id,business_date,prize_id,prize_name,expires_at) values(mid,test_day,p.id,p.name,((test_day+1)::timestamp+interval '5 hours') at time zone 'Asia/Tokyo');
   insert into public.ring_rating_results(member_id,play_date,net_change) values(mid,test_day,10000);
  end loop;
  perform public.crown_point_sync_visits(mid);
  if (select (public.crown_points_member(tok)->>'balance')::int)<>tier.points then raise exception 'tier points mismatch';end if;
  if exists(select 1 from public.crown_weekly_calc(date '2027-01-04','ring',date '2027-01-10') w where w.member_id=mid and (w.gacha_bonus<>0 or w.delta<>w.normal_delta)) then raise exception 'weekly gacha bonus retained';end if;
  x:=public.crown_point_exchange(tok,tier.kind,gen_random_uuid());rid:=(x->>'reward_id')::uuid;
  if not exists(select 1 from public.crown_reward_grants where id=rid and kind=tier.kind and source_type='point' and use_mode='single') then raise exception 'wrong ticket kind';end if;
  if (select (public.crown_points_member(tok)->>'balance')::int)<>0 then raise exception 'tier redemption balance';end if;
  r1:=public.crown_reward_request(tok,rid);r2:=public.crown_reward_request(tok,rid);
  if r1->>'request_id' is distinct from r2->>'request_id' then raise exception 'duplicate use request';end if;
  delete from public.ring_rating_results where member_id=mid and play_date=date '2027-01-04';
  perform public.crown_point_sync_visits(mid);
  if not exists(select 1 from public.crown_reward_grants where id=rid and review_key like 'point:visit:%' and revoked_at is null) then raise exception 'used credit correction not flagged';end if;
 end loop;
end $$;

set constraints all immediate;
rollback;
