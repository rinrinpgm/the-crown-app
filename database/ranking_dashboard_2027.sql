-- Read-only, QR-authenticated weekly board.
-- Reuse the existing authoritative live/frozen ranking and expose only the
-- existing public row fields plus the zero-based position of the verified member.
-- No tables, policies, calculations, rewards or existing RPCs are changed.
create function public.crown_weekly_member_board(p_qr_token uuid, p_week date, p_format text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
 member uuid;
 board jsonb;
 rows_public jsonb;
 my_index integer;
begin
 -- This member site uses QR capability tokens, not Supabase Auth sessions.
 -- Validate ownership before any privileged ranking lookup.
 select m.id into member from public.members m
 where m.qr_token = p_qr_token and m.status = 'active';
 if member is null then return null; end if;

 board := public.crown_weekly_data(p_week, p_format, true);
 select coalesce(jsonb_agg(value - 'member_id' - 'ring_net' - 'average_rank' order by ordinality), '[]'::jsonb),
        min((ordinality-1)::integer) filter (where value->>'member_id' = member::text)
 into rows_public, my_index
 from jsonb_array_elements(board->'rows') with ordinality;

 -- Do not return internal/staff-only fields, other member identifiers or tokens.
 return jsonb_build_object(
   'status', board->'status',
   'week_start', board->'week_start',
   'week_end', board->'week_end',
   'reward_start', board->'reward_start',
   'reward_end', board->'reward_end',
   'revision', board->'revision',
   'rows', rows_public,
   'my_index', my_index
 );
end;
$$;
revoke all on function public.crown_weekly_member_board(uuid,date,text) from public, anon, authenticated;
grant execute on function public.crown_weekly_member_board(uuid,date,text) to anon, authenticated;
