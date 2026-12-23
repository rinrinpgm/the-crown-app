-- January limited campaign. 4 weeks; preserve the final week's rewards and all existing history.
CREATE OR REPLACE FUNCTION public.crown_weekly_confirm(p_week date, p_format text, p_reconfirm boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare staff_id uuid; previous_revision integer; new_id uuid; board jsonb; d date:=public.crown_weekly_business_date();
begin
 staff_id:=public.crown_weekly_staff_id(coalesce(p_reconfirm,false));
 if staff_id is null then raise exception 'Staff or admin permission required' using errcode='42501'; end if;
 if p_week is null or p_format is null or p_format not in ('tournament','ring') or p_week<date '2027-01-04' or p_week>date '2027-01-25' or extract(isodow from p_week)<>1 then raise exception 'Invalid weekly period or category'; end if;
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
end $function$;

CREATE OR REPLACE FUNCTION public.crown_weekly_data(p_week date, p_format text, p_staff boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare d date:=public.crown_weekly_business_date(); snapshot public.crown_weekly_periods%rowtype;
 live_rows jsonb; frozen_rows jsonb; rows_json jsonb; review boolean:=false;
begin
 if p_week is null or p_format is null or p_format not in ('tournament','ring') or p_week<date '2027-01-04' or p_week>date '2027-01-25' or extract(isodow from p_week)<>1 then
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
end $function$;

CREATE OR REPLACE FUNCTION public.crown_reward_week_sync(p_period uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare p public.crown_weekly_periods%rowtype; d date;
begin
 select * into p from public.crown_weekly_periods where id=p_period;
 if p.id is null then raise exception 'Unknown confirmed week'; end if;
 if p.week_start<date '2027-01-04' or p.week_start>date '2027-01-25' or extract(isodow from p.week_start)<>1 then raise exception 'Invalid weekly campaign period'; end if;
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
end $function$;