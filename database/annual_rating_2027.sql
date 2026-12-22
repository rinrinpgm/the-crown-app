-- CROWN annual season: additive migration, 2026 history unchanged
create table public.poker_rating_year_profiles (
 member_id uuid not null references public.members(id) on delete restrict,
 season_year integer not null check (season_year between 2027 and 9998),
 enabled boolean not null default true,
 current_rating integer not null default 1500,
 peak_rating integer not null default 1500,
 games_played integer not null default 0,
 wins integer not null default 0,
 itm_count integer not null default 0,
 current_rank text,
 peak_rank text,
 updated_at timestamptz not null default now(),
 primary key (member_id, season_year)
);
alter table public.poker_rating_year_profiles enable row level security;
revoke all on public.poker_rating_year_profiles from public, anon, authenticated;

create function public.crown_rating_year() returns integer
 language sql stable set search_path = pg_catalog as $$
 select extract(year from ((now() at time zone 'Asia/Tokyo')-interval '5 hours')::date)::integer
$$;
revoke all on function public.crown_rating_year() from public;
grant execute on function public.crown_rating_year() to anon, authenticated;

create function public.crown_ring_delta(p_net integer) returns integer
 language sql immutable set search_path = pg_catalog as $$
 select case when coalesce(p_net,0)=0 then 0 when abs(p_net::bigint)>=100000 then 40*sign(p_net) when abs(p_net::bigint)>=50000 then 30*sign(p_net) when abs(p_net::bigint)>=30000 then 20*sign(p_net) when abs(p_net::bigint)>=10000 then 10*sign(p_net) else 5*sign(p_net) end::integer
$$;
revoke all on function public.crown_ring_delta(integer) from public;

create function public.crown_poker_season_stats(p_member uuid, p_year integer)
 returns table(member_id uuid, enabled boolean, normal_rating integer, current_rating integer, peak_rating integer, normal_peak integer, games_played integer, wins integer, itm_count integer, current_rank text, peak_rank text, bonus integer, bonus_dates date[])
 language plpgsql stable set search_path = public, pg_catalog as $$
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
   from public.daily_gacha_draws d where d.member_id=p_member and d.business_date>=make_date(p_year,1,1) and d.business_date<make_date(p_year+1,1,1)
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
end $$;
revoke all on function public.crown_poker_season_stats(uuid,integer) from public,anon,authenticated;

create function public.crown_member_poker_season(p_qr_token uuid,p_year integer)
 returns table(member_id uuid, enabled boolean, normal_rating integer, current_rating integer, peak_rating integer, normal_peak integer, games_played integer, wins integer, itm_count integer, current_rank text, peak_rank text, bonus integer, bonus_dates date[])
 language sql stable security definer set search_path=public,pg_catalog as $$
 select s.* from public.members m cross join lateral public.crown_poker_season_stats(m.id,p_year) s
 where m.qr_token=p_qr_token and m.status='active' and p_year between 2026 and public.crown_rating_year()
$$;
revoke all on function public.crown_member_poker_season(uuid,integer) from public;
grant execute on function public.crown_member_poker_season(uuid,integer) to anon,authenticated;

create function public.crown_poker_year_leaderboard(p_year integer)
 returns table(member_id uuid, display_name text, current_rating integer, games_played integer, current_rank text)
 language sql stable security definer set search_path=public,pg_catalog as $$
 select m.id,coalesce(nullif(m.nickname,''),nullif(m.display_name,''),'PLAYER')::text,s.current_rating,s.games_played,s.current_rank
 from public.members m cross join lateral public.crown_poker_season_stats(m.id,p_year) s
 where p_year between 2026 and public.crown_rating_year() and ((p_year=2026 and m.registered_at < timestamptz '2027-01-01 05:00+09' and exists(select 1 from public.poker_rating_profiles p where p.member_id=m.id)) or (p_year>=2027 and m.status='active'))
 order by s.current_rating desc,s.games_played desc,2 asc
$$;
revoke all on function public.crown_poker_year_leaderboard(integer) from public;
grant execute on function public.crown_poker_year_leaderboard(integer) to anon,authenticated;

create function public.crown_ring_year_leaderboard(p_year integer)
 returns table(member_id uuid, display_name text, current_rating integer, games_played integer)
 language sql stable security definer set search_path=public,pg_catalog as $$
 select m.id,coalesce(nullif(m.nickname,''),nullif(m.display_name,''),'PLAYER')::text,1500+coalesce(sum(public.crown_ring_delta(r.net_change)),0)::integer,count(r.id)::integer
 from public.members m left join public.ring_rating_results r on r.member_id=m.id and r.play_date>=make_date(p_year,1,1) and r.play_date<make_date(p_year+1,1,1)
 where p_year between 2026 and public.crown_rating_year() and (p_year=2026 or m.status='active')
 group by m.id,m.nickname,m.display_name
 having count(r.id)>0
 order by 3 desc,4 desc,2 asc
$$;
revoke all on function public.crown_ring_year_leaderboard(integer) from public;
grant execute on function public.crown_ring_year_leaderboard(integer) to anon,authenticated;

create function public.crown_staff_year_profiles(p_year integer)
 returns table(member_id uuid, enabled boolean, current_rating integer, normal_rating integer, bonus integer, games_played integer, current_rank text)
 language plpgsql stable security definer set search_path=public,pg_catalog as $$
 begin
 if not exists(select 1 from public.staff where auth_user_id=auth.uid() and active) then raise exception 'staff only';end if;
 if p_year < 2026 or p_year>public.crown_rating_year()+1 then raise exception 'invalid year';end if;
 return query select m.id,coalesce(l.enabled,true),s.current_rating,s.normal_rating,s.bonus,s.games_played,s.current_rank
 from public.members m left join public.poker_rating_profiles l on l.member_id=m.id
 cross join lateral public.crown_poker_season_stats(m.id,p_year) s where m.status='active';
 end $$;
revoke all on function public.crown_staff_year_profiles(integer) from public,anon;
grant execute on function public.crown_staff_year_profiles(integer) to authenticated;

CREATE OR REPLACE FUNCTION public.recalculate_poker_ratings()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

declare
  r record;
  v_before integer;
  v_games integer;
  v_actual numeric;
  v_expected numeric;
  v_k numeric;
  v_size numeric;
  v_change integer;
  v_after integer;
  v_rank text;
  v_peak_rank text;

begin

  if not exists(
    select 1
    from public.staff
    where auth_user_id = auth.uid()
      and active = true
  ) then
    raise exception 'staff only';
  end if;


  perform pg_advisory_xact_lock(771925, 1);
  -- 全Ratingプロフィールを再計算前の状態へ戻す
  -- SupabaseのWHERE必須チェックに対応
  update public.poker_rating_profiles
  set
    current_rating = 1500,
    peak_rating = 1500,
    games_played = 0,
    wins = 0,
    itm_count = 0,
    current_rank = null,
    peak_rank = null,
    updated_at = now()
  where member_id is not null;


  -- 古い大会から順番に再計算
  for r in

    select
      pr.*,
      t.event_date,
      t.start_time

    from public.poker_rating_results pr

    join public.tournaments t
      on t.id = pr.tournament_id
    where t.event_date < date '2027-01-01'

    order by
      t.event_date asc,
      t.start_time asc,
      pr.created_at asc,
      pr.id asc

  loop

    insert into public.poker_rating_profiles(
      member_id,
      enabled
    )
    values(
      r.member_id,
      true
    )
    on conflict(member_id)
    do nothing;


    select
      current_rating,
      games_played,
      current_rank,
      peak_rank

    into
      v_before,
      v_games,
      v_rank,
      v_peak_rank

    from public.poker_rating_profiles

    where member_id = r.member_id

    for update;


    -- 順位スコア
    v_actual :=
      (
        r.field_size
        - r.finish_rank
        + 0.5
      )
      / r.field_size::numeric;


    -- 現在Ratingから期待成績
    v_expected :=
      1 /
      (
        1 +
        power(
          10::numeric,
          (1500 - v_before) / 400::numeric
        )
      );


    -- 最初の5大会はPROVISIONAL補正
    v_k :=
      case
        when v_games < 5 then 96
        else 64
      end;


    -- 大会規模補正
    v_size :=
      greatest(
        0.90::numeric,
        least(
          1.20::numeric,
          1 + 0.12 * ln(
            r.field_size::numeric / 10
          )
        )
      );


    v_change :=
      round(
        v_k
        * v_size
        * (v_actual - v_expected)
      );


    v_after :=
      v_before + v_change;


    update public.poker_rating_results
    set
      rating_before = v_before,
      rating_change = v_change,
      rating_after = v_after,
      formula_version = 3
    where id = r.id;


    -- 5大会終了後から正式ランク
    if v_games + 1 >= 5 then

      if v_games + 1 = 5
         or v_rank is null then

        v_rank :=
          public.poker_rating_rank(v_after);

      else

        v_rank :=
          public.poker_rating_next_rank(
            v_rank,
            v_after
          );

      end if;


      -- 最高到達ランク
      if
        v_peak_rank is null
        or array_position(
          array[
            'BRONZE',
            'SILVER',
            'GOLD',
            'PLATINUM',
            'DIAMOND',
            'CROWN'
          ],
          v_rank
        )
        >
        array_position(
          array[
            'BRONZE',
            'SILVER',
            'GOLD',
            'PLATINUM',
            'DIAMOND',
            'CROWN'
          ],
          v_peak_rank
        )
      then

        v_peak_rank := v_rank;

      end if;

    end if;


    update public.poker_rating_profiles
    set
      current_rating = v_after,

      peak_rating =
        greatest(
          peak_rating,
          v_after
        ),

      games_played =
        games_played + 1,

      wins =
        wins +
        case
          when r.finish_rank = 1 then 1
          else 0
        end,

      itm_count =
        itm_count +
        case
          when r.itm_count > 0
           and r.finish_rank <= r.itm_count
          then 1
          else 0
        end,

      current_rank = v_rank,
      peak_rank = v_peak_rank,
      updated_at = now()

    where member_id = r.member_id;

  end loop;

end
$function$;

CREATE OR REPLACE FUNCTION public.crown_recalculate_rating_year(p_year integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

declare
  r record;
  v_before integer;
  v_games integer;
  v_actual numeric;
  v_expected numeric;
  v_k numeric;
  v_size numeric;
  v_change integer;
  v_after integer;
  v_rank text;
  v_peak_rank text;

begin

  if not exists(
    select 1
    from public.staff
    where auth_user_id = auth.uid()
      and active = true
  ) then
    raise exception 'staff only';
  end if;


  if p_year < 2027 or p_year > 9998 then raise exception 'invalid rating year'; end if;
  perform pg_advisory_xact_lock(771925, 1);
  -- 全Ratingプロフィールを再計算前の状態へ戻す
  -- SupabaseのWHERE必須チェックに対応
  update public.poker_rating_year_profiles
  set
    current_rating = 1500,
    peak_rating = 1500,
    games_played = 0,
    wins = 0,
    itm_count = 0,
    current_rank = null,
    peak_rank = null,
    updated_at = now()
  where season_year = p_year;


  -- 古い大会から順番に再計算
  for r in

    select
      pr.*,
      t.event_date,
      t.start_time

    from public.poker_rating_results pr

    join public.tournaments t
      on t.id = pr.tournament_id
    where t.event_date >= make_date(p_year,1,1) and t.event_date < make_date(p_year+1,1,1)

    order by
      t.event_date asc,
      t.start_time asc,
      pr.created_at asc,
      pr.id asc

  loop

    insert into public.poker_rating_year_profiles(
      member_id,
      season_year,
      enabled
    )
    values(
      r.member_id,
      p_year,
      true
    )
    on conflict(member_id,season_year)
    do nothing;


    select
      current_rating,
      games_played,
      current_rank,
      peak_rank

    into
      v_before,
      v_games,
      v_rank,
      v_peak_rank

    from public.poker_rating_year_profiles

    where member_id = r.member_id and season_year = p_year

    for update;


    -- 順位スコア
    v_actual :=
      (
        r.field_size
        - r.finish_rank
        + 0.5
      )
      / r.field_size::numeric;


    -- 現在Ratingから期待成績
    v_expected :=
      1 /
      (
        1 +
        power(
          10::numeric,
          (1500 - v_before) / 400::numeric
        )
      );


    -- 最初の5大会はPROVISIONAL補正
    v_k :=
      case
        when v_games < 5 then 96
        else 64
      end;


    -- 大会規模補正
    v_size :=
      greatest(
        0.90::numeric,
        least(
          1.20::numeric,
          1 + 0.12 * ln(
            r.field_size::numeric / 10
          )
        )
      );


    v_change :=
      round(
        v_k
        * v_size
        * (v_actual - v_expected)
      );


    v_after :=
      v_before + v_change;


    update public.poker_rating_results
    set
      rating_before = v_before,
      rating_change = v_change,
      rating_after = v_after,
      formula_version = 3
    where id = r.id;


    -- 5大会終了後から正式ランク
    if v_games + 1 >= 5 then

      if v_games + 1 = 5
         or v_rank is null then

        v_rank :=
          public.poker_rating_rank(v_after);

      else

        v_rank :=
          public.poker_rating_next_rank(
            v_rank,
            v_after
          );

      end if;


      -- 最高到達ランク
      if
        v_peak_rank is null
        or array_position(
          array[
            'BRONZE',
            'SILVER',
            'GOLD',
            'PLATINUM',
            'DIAMOND',
            'CROWN'
          ],
          v_rank
        )
        >
        array_position(
          array[
            'BRONZE',
            'SILVER',
            'GOLD',
            'PLATINUM',
            'DIAMOND',
            'CROWN'
          ],
          v_peak_rank
        )
      then

        v_peak_rank := v_rank;

      end if;

    end if;


    update public.poker_rating_year_profiles
    set
      current_rating = v_after,

      peak_rating =
        greatest(
          peak_rating,
          v_after
        ),

      games_played =
        games_played + 1,

      wins =
        wins +
        case
          when r.finish_rank = 1 then 1
          else 0
        end,

      itm_count =
        itm_count +
        case
          when r.itm_count > 0
           and r.finish_rank <= r.itm_count
          then 1
          else 0
        end,

      current_rank = v_rank,
      peak_rank = v_peak_rank,
      updated_at = now()

    where member_id = r.member_id and season_year = p_year;

  end loop;

end
$function$;

create function public.crown_recalculate_for_tournament(p_tournament_id uuid) returns void language plpgsql security invoker set search_path=public,pg_catalog as $$
 declare y integer;
 begin
 if not exists(select 1 from public.staff where auth_user_id=auth.uid() and active) then raise exception 'staff only';end if;
 select extract(year from t.event_date)::integer into y from public.tournaments t where t.id=p_tournament_id;
 if y is null then raise exception '大会が見つかりません';end if;
 if y<2027 then perform public.recalculate_poker_ratings();else perform public.crown_recalculate_rating_year(y);end if;
 end $$;
revoke all on function public.crown_recalculate_for_tournament(uuid) from public,anon,authenticated;
revoke all on function public.crown_recalculate_rating_year(integer) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.finalize_poker_rating_results(p_tournament_id uuid, p_field_size integer, p_itm_count integer, p_results jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

declare

  x jsonb;
  v_member uuid;
  v_rank integer;

begin

  if not exists(
    select 1
    from public.staff
    where auth_user_id = auth.uid()
      and active = true
  ) then
    raise exception 'staff only';
  end if;


  if p_field_size < 2 then
    raise exception '実プレイヤー数が不正です';
  end if;


  if p_itm_count < 0
     or p_itm_count > p_field_size then
    raise exception 'ITM人数が不正です';
  end if;


  if exists(
    select 1
    from public.poker_rating_results
    where tournament_id = p_tournament_id
  ) then

    raise exception
      'この大会はRating確定済みです。修正機能を使用してください';

  end if;


  for x in
    select *
    from jsonb_array_elements(p_results)
  loop

    v_member :=
      (x->>'member_id')::uuid;

    v_rank :=
      (x->>'finish_rank')::integer;


    if v_rank < 1
       or v_rank > p_field_size then

      raise exception '順位が不正です';

    end if;


    insert into public.poker_rating_results(

      tournament_id,
      member_id,
      field_size,
      itm_count,
      finish_rank,

      rating_before,
      rating_change,
      rating_after,

      formula_version

    )

    values(

      p_tournament_id,
      v_member,
      p_field_size,
      p_itm_count,
      v_rank,

      1500,
      0,
      1500,

      3

    );

  end loop;


  perform pg_advisory_xact_lock(771925, 1);
  -- 全履歴を時系列で再計算
  perform public.crown_recalculate_for_tournament(p_tournament_id);

end
$function$;

CREATE OR REPLACE FUNCTION public.correct_poker_rating_results(p_tournament_id uuid, p_field_size integer, p_itm_count integer, p_results jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$

declare

  x jsonb;
  v_member uuid;
  v_rank integer;

begin

  if not exists(
    select 1
    from public.staff
    where auth_user_id = auth.uid()
      and active = true
  ) then
    raise exception 'staff only';
  end if;


  if p_field_size < 2 then
    raise exception '実プレイヤー数が不正です';
  end if;


  if p_itm_count < 0
     or p_itm_count > p_field_size then
    raise exception 'ITM人数が不正です';
  end if;


  perform pg_advisory_xact_lock(771925, 1);
  -- その大会の旧データだけ削除
  delete from public.poker_rating_results
  where tournament_id = p_tournament_id;


  -- 修正版を登録
  for x in
    select *
    from jsonb_array_elements(p_results)
  loop

    v_member :=
      (x->>'member_id')::uuid;

    v_rank :=
      (x->>'finish_rank')::integer;


    if v_rank < 1
       or v_rank > p_field_size then

      raise exception '順位が不正です';

    end if;


    insert into public.poker_rating_results(

      tournament_id,
      member_id,
      field_size,
      itm_count,
      finish_rank,

      rating_before,
      rating_change,
      rating_after,

      formula_version

    )

    values(

      p_tournament_id,
      v_member,
      p_field_size,
      p_itm_count,
      v_rank,

      1500,
      0,
      1500,

      3

    );

  end loop;


  -- 修正後、履歴をすべて再計算
  perform public.crown_recalculate_for_tournament(p_tournament_id);

end
$function$;

CREATE OR REPLACE FUNCTION public.delete_poker_rating_results(p_tournament_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform pg_advisory_xact_lock(771925, 1);
  -- 管理スタッフのみ実行可能
  if not exists (
    select 1
    from public.staff
    where auth_user_id = auth.uid()
      and active = true
  ) then
    raise exception 'staff only';
  end if;

  -- Rating結果が存在するか確認
  if not exists (
    select 1
    from public.poker_rating_results
    where tournament_id = p_tournament_id
  ) then
    raise exception 'Rating結果が見つかりません';
  end if;

  -- この大会のRating結果だけ削除
  delete from public.poker_rating_results
  where tournament_id = p_tournament_id;

  -- 削除後、全Ratingを時系列で再計算
  perform public.crown_recalculate_for_tournament(p_tournament_id);
end;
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
   select 1500+coalesce(sum(public.crown_ring_delta(r.net_change)),0)::integer into v_ring from public.ring_rating_results r where r.member_id=v_member and r.play_date>=make_date(public.crown_rating_year(),1,1) and r.play_date<make_date(public.crown_rating_year()+1,1,1);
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
   select 1500+coalesce(sum(public.crown_ring_delta(r.net_change)),0)::integer into v_ring from public.ring_rating_results r where r.member_id=v_member and r.play_date>=make_date(public.crown_rating_year(),1,1) and r.play_date<make_date(public.crown_rating_year()+1,1,1);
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
create function public.crown_protect_finalized_tournament_year() returns trigger language plpgsql set search_path=public,pg_catalog as $$
 begin
 if extract(year from new.event_date)<>extract(year from old.event_date) and exists(select 1 from public.poker_rating_results r where r.tournament_id=old.id) then
 raise exception 'Rating確定済み大会の年度は変更できません。管理者へ確認してください。';
 end if;
 return new;
 end $$;
revoke all on function public.crown_protect_finalized_tournament_year() from public,anon,authenticated;
create trigger crown_protect_tournament_year before update of event_date on public.tournaments for each row execute function public.crown_protect_finalized_tournament_year();

create function public.crown_staff_month_rating_deltas(p_month date)
 returns table(member_id uuid,delta integer)
 language plpgsql stable security definer set search_path=public,pg_catalog as $$
 begin
 if not exists(select 1 from public.staff where auth_user_id=auth.uid() and active) then raise exception 'staff only';end if;
 if p_month<>date_trunc('month',p_month)::date or p_month<date '2027-01-01' then raise exception 'invalid month';end if;
 return query
 select q.member_id,sum(q.delta)::integer from (
 select r.member_id,r.rating_change as delta from public.poker_rating_results r join public.tournaments t on t.id=r.tournament_id where t.event_date>=p_month and t.event_date<(p_month+interval '1 month')::date
 union all
 select d.member_id,1 from public.daily_gacha_draws d where d.business_date>=p_month and d.business_date<(p_month+interval '1 month')::date
 ) q group by q.member_id;
 end $$;
revoke all on function public.crown_staff_month_rating_deltas(date) from public,anon;
grant execute on function public.crown_staff_month_rating_deltas(date) to authenticated;
