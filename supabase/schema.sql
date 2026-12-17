-- Gravity Music — Supabase schema for optional cloud sync of liked songs + playlists.
--
-- Design notes:
--   • The app stays offline-first: Hive ('LibraryBox') remains the source of
--     truth on-device. These tables are a per-user MIRROR for backup + sync.
--   • Liked songs are stored in full (small, and the primary signal).
--   • Playlists store the resolved track snapshot (faithful restore, no
--     re-import) PLUS the original Spotify/Apple URL as metadata, so the app
--     can offer an opt-in "Refresh from source" without auto-re-importing.
--   • Row Level Security ties every row to auth.uid(), so the shipped anon key
--     is safe — a user can only ever read/write their own rows.
--
-- Run in the Supabase SQL editor (Dashboard → SQL Editor → New query). The whole
-- file is idempotent — re-running it is safe and is how you apply later additions.

-- ── Liked songs ─────────────────────────────────────────────────────────────
create table if not exists public.liked_songs (
  user_id    uuid not null references auth.users on delete cascade,
  video_id   text not null,
  title      text,
  artist     text,
  thumbnail  text,
  duration   text,
  liked_at   timestamptz not null default now(),
  primary key (user_id, video_id)
);

-- ── Playlists (tracks stored inline as jsonb to mirror LocalPlaylist) ────────
create table if not exists public.playlists (
  user_id      uuid not null references auth.users on delete cascade,
  id           text not null,                 -- reuse LocalPlaylist.id
  name         text not null,
  created_at   timestamptz,
  tracks       jsonb not null default '[]'::jsonb,  -- List<LibraryTrack.toMap()>
  source_url   text,                          -- original Spotify/Apple link (nullable)
  source_type  text,                          -- 'spotify' | 'apple' | null
  updated_at   timestamptz not null default now(),  -- last-write-wins key
  primary key (user_id, id)
);

-- ── Row Level Security ──────────────────────────────────────────────────────
alter table public.liked_songs enable row level security;
alter table public.playlists  enable row level security;

-- Dropped first so this file stays re-runnable: CREATE POLICY has no
-- "if not exists" form, and re-running without these raises 42710.
drop policy if exists "own_liked_songs" on public.liked_songs;
create policy "own_liked_songs"
  on public.liked_songs for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "own_playlists" on public.playlists;
create policy "own_playlists"
  on public.playlists for all
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

-- ── Feedback (anonymous, no account required) ───────────────────────────────
--
-- Unlike liked_songs/playlists above, this table is NOT tied to auth.uid():
-- feedback must work for users who never sign in. That means the shipped anon
-- key can write here, so the table is deliberately locked down:
--
--   • INSERT only — anon cannot select/update/delete, so nobody can read (or
--     scrape) anyone else's feedback with the public key.
--   • Rate-limited per installation_id by a trigger, so the key can't be
--     extracted from the APK and used to flood the table.
--   • installation_id is the same anonymous UUID HeartbeatService uses. It is
--     NOT a user id — it identifies an install, so repeat feedback from one
--     person can be grouped and rate-limited, nothing more.
--
-- `name` is NULL when the user left it blank. Store NULL rather than the
-- literal 'Anonymous' so "chose not to say" stays distinguishable from someone
-- actually named Anonymous, and the display wording can change later.
-- Read it back with: coalesce(name, 'Anonymous').

create table if not exists public.feedback (
  id              uuid primary key default gen_random_uuid(),
  installation_id text not null,
  -- Nullable on purpose: the app made this field mandatory later, so rows
  -- submitted before that still carry NULL. Read with coalesce(name, '—').
  name            text,
  category        text not null default 'other',         -- idea | bug | other
  message         text not null check (length(trim(message)) between 1 and 4000),
  app_version     text,
  platform        text,
  created_at      timestamptz not null default now()
);

-- Added after the table shipped, so bring existing deployments forward. Both
-- statements are no-ops on a database that already has them, keeping this file
-- safe to re-run start to finish.
alter table public.feedback
  add column if not exists category text not null default 'other';

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'feedback_category_check'
  ) then
    alter table public.feedback
      add constraint feedback_category_check
      check (category in ('idea', 'bug', 'other'));
  end if;
end $$;

-- Recent app activity, only when the user leaves that switch on (steps such as
-- "Opened Search", never song names or searches). Plain text, about 5 KB at
-- most; emptied after 30 days by the `feedback-logs-cleanup` job at the end of
-- this file. The size limit matches ActivityLog.maxExportLength in the app.
alter table public.feedback
  add column if not exists logs text
  constraint feedback_logs_size check (length(logs) <= 8192);

create index if not exists feedback_created_at_idx
  on public.feedback (created_at desc);

alter table public.feedback enable row level security;

-- Anyone (signed in or not) may submit; nobody may read back through the API.
-- Read feedback in the Supabase dashboard / SQL editor, which bypasses RLS.
drop policy if exists "anon_can_submit_feedback" on public.feedback;
create policy "anon_can_submit_feedback"
  on public.feedback for insert
  to anon, authenticated
  with check (true);

-- REVOKE ALL, not just select/update/delete: Supabase grants ALL on public
-- tables to anon/authenticated by default, and that includes TRUNCATE — which
-- RLS does NOT restrict. Without this, anyone with the shipped anon key could
-- wipe the table. Grant back only INSERT.
revoke all on public.feedback from anon, authenticated;
grant insert on public.feedback to anon, authenticated;

-- Rate limit: max 5 submissions per install per hour. SECURITY DEFINER so the
-- count can run even though anon has no SELECT on the table.
create or replace function public.feedback_rate_limit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  recent integer;
begin
  select count(*) into recent
    from public.feedback
   where installation_id = new.installation_id
     and created_at > now() - interval '1 hour';

  if recent >= 5 then
    raise exception 'Feedback rate limit reached. Please try again later.'
      using errcode = 'check_violation';
  end if;

  return new;
end;
$$;

drop trigger if exists feedback_rate_limit_trg on public.feedback;
create trigger feedback_rate_limit_trg
  before insert on public.feedback
  for each row execute function public.feedback_rate_limit();

-- ── Community recommendations (aggregate-only, opt-out) ─────────────────────
--
-- Powers "Popular on Gravity", "More like this" and the community share of
-- "up next" (CommunityService in the app). Built from signed-in users' synced
-- playlists (+ liked songs, for popularity), EXCEPT users who opted out.
--
-- Privacy model:
--   • The summaries live in the private `community` schema. It is not exposed
--     through the API and anon/authenticated have no grants on it. (RLS does
--     not apply to materialized views, so this — not RLS — is what keeps the
--     raw counts unreachable.)
--   • Clients call only community_home() / community_related(), which return
--     song metadata — never user ids, never per-song counts.
--   • Minimum crowd sizes: a song is "popular" only when ≥5 distinct users
--     have it; two songs "go well together" only when ≥3 distinct users keep
--     both in one playlist. Raise these as the user base grows (2026-12:
--     ~150 users with playlists → 73 popular songs, ~865 pairs).
--   • Rebuilt nightly by pg_cron, so an opt-out takes effect at the next
--     rebuild (within 24h).
--
-- Cost on the free plan: the summaries are well under 1 MB. The rebuild is
-- the only heavy part, so it never runs from this file (see `with no data`
-- below): pg_cron does it nightly, inside the database.

-- Opt-out: a row here = "don't use my library". Each user sees only their own.
create table if not exists public.community_opt_out (
  user_id    uuid primary key default auth.uid()
             references auth.users on delete cascade,
  created_at timestamptz not null default now()
);

alter table public.community_opt_out enable row level security;

drop policy if exists "own_community_opt_out" on public.community_opt_out;
create policy "own_community_opt_out"
  on public.community_opt_out for all
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

revoke all on public.community_opt_out from anon;

create schema if not exists community;
revoke all on schema community from public, anon, authenticated;

-- Both summaries are created EMPTY (`with no data`) and filled by
-- community.refresh() — normally the nightly pg_cron job below, which runs
-- inside the database with no SQL-editor timeout. Building them inline here
-- timed out the editor ("upstream timeout") on ~450 playlists / ~44k tracks.
-- Until the first fill, community_home() errors and the app simply shows no
-- community shelves (it backs off and retries; nothing is cached).
--
-- Dropped and recreated so re-running this file applies definition changes
-- (which also empties them until the next refresh).
drop materialized view if exists community.related;
drop materialized view if exists community.popular;

-- Songs held by ≥5 people (in a playlist or liked).
create materialized view community.popular as
with held as (
  select p.user_id,
         x->>'videoId'   as video_id,
         x->>'title'     as title,
         x->>'artist'    as artist,
         x->>'thumbnail' as thumbnail,
         x->>'duration'  as duration
  from public.playlists p
  cross join lateral jsonb_array_elements(
    case when jsonb_typeof(p.tracks) = 'array' then p.tracks else '[]'::jsonb end
  ) x
  union all
  select user_id, video_id, title, artist, thumbnail, duration
  from public.liked_songs
)
select video_id,
       max(title)     as title,
       max(artist)    as artist,
       max(thumbnail) as thumbnail,
       max(duration)  as duration,
       count(distinct user_id) as users
from held h
where coalesce(video_id, '') <> ''
  and not exists (select 1 from public.community_opt_out o
                  where o.user_id = h.user_id)
group by video_id
having count(distinct user_id) >= 5
with no data;

create unique index popular_video_id on community.popular (video_id);

-- "Goes well together": pairs ≥3 people keep in the same playlist, the 20
-- strongest per song, both directions, with the related song's metadata.
--
-- Performance — pairing every song with every other song in its playlist is
-- quadratic, so:
--   • `common`: a pair can only reach 3 users if BOTH songs are in ≥3 users'
--     playlists, so every other song is dropped before pairing, and the rest
--     get small integer ids (`sid`) so the pair rows are cheap to hash/sort.
--   • `user_pairs` de-duplicates per user first (a pair in two of one user's
--     playlists counts once), so the final count is a plain count(*) instead
--     of a sort-heavy count(distinct).
--   • Playlists over 300 tracks are skipped for pairing entirely.
create materialized view community.related as
with listed as (
  select distinct p.user_id, p.id as playlist_id, x->>'videoId' as video_id
  from public.playlists p
  cross join lateral jsonb_array_elements(
    case when jsonb_typeof(p.tracks) = 'array' then p.tracks else '[]'::jsonb end
  ) x
  where jsonb_typeof(p.tracks) = 'array'
    and jsonb_array_length(p.tracks) between 2 and 300
    and coalesce(x->>'videoId', '') <> ''
    and not exists (select 1 from public.community_opt_out o
                    where o.user_id = p.user_id)
),
common as (
  select video_id, row_number() over (order by video_id) as sid
  from listed
  group by video_id
  having count(distinct user_id) >= 3
),
tracks as (
  select l.user_id, l.playlist_id, c.sid
  from listed l
  join common c on c.video_id = l.video_id
),
user_pairs as (
  select distinct a.user_id, a.sid as a, b.sid as b
  from tracks a
  join tracks b on b.user_id = a.user_id
               and b.playlist_id = a.playlist_id
               and a.sid < b.sid
),
pairs as (
  select a, b, count(*) as users
  from user_pairs
  group by a, b
  having count(*) >= 3
),
both_ways as (
  select a as sid, b as rsid, users from pairs
  union all
  select b, a, users from pairs
),
ranked as (
  select sid, rsid, users,
         row_number() over (partition by sid order by users desc, rsid) as rn
  from both_ways
),
top as (
  select r.users, cs.video_id, cr.video_id as related_id
  from ranked r
  join common cs on cs.sid = r.sid
  join common cr on cr.sid = r.rsid
  where r.rn <= 20
),
meta as (
  select distinct on (x->>'videoId')
         x->>'videoId'   as video_id,
         x->>'title'     as title,
         x->>'artist'    as artist,
         x->>'thumbnail' as thumbnail,
         x->>'duration'  as duration
  from public.playlists p
  cross join lateral jsonb_array_elements(
    case when jsonb_typeof(p.tracks) = 'array' then p.tracks else '[]'::jsonb end
  ) x
  where x->>'videoId' in (select related_id from top)
    and not exists (select 1 from public.community_opt_out o
                    where o.user_id = p.user_id)
  order by x->>'videoId', p.updated_at desc
)
select t.video_id, t.related_id, t.users,
       m.title, m.artist, m.thumbnail, m.duration
from top t
join meta m on m.video_id = t.related_id
with no data;

create unique index related_pk on community.related (video_id, related_id);

revoke all on all tables in schema community from public, anon, authenticated;

-- The app's daily call: up to 80 popular songs + the ids that have matches
-- (so the app asks community_related only for those).
drop function if exists public.community_home();
create function public.community_home()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'popular', coalesce((
      select jsonb_agg(jsonb_build_object(
               'video_id', p.video_id, 'title', p.title, 'artist', p.artist,
               'thumbnail', p.thumbnail, 'duration', p.duration)
             order by p.users desc, p.video_id)
      from (select * from community.popular
            order by users desc, video_id limit 80) p
    ), '[]'::jsonb),
    'related_ids', coalesce((
      select jsonb_agg(distinct r.video_id) from community.related r
    ), '[]'::jsonb)
  );
$$;

-- Up to 10 songs that go well with `vid`, strongest first. Counts omitted.
drop function if exists public.community_related(text);
create function public.community_related(vid text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'video_id', r.related_id, 'title', r.title, 'artist', r.artist,
           'thumbnail', r.thumbnail, 'duration', r.duration)
         order by r.users desc, r.related_id), '[]'::jsonb)
  from (select * from community.related
        where video_id = vid
        order by users desc, related_id limit 10) r;
$$;

revoke all on function public.community_home() from public;
revoke all on function public.community_related(text) from public;
grant execute on function public.community_home() to anon, authenticated;
grant execute on function public.community_related(text) to anon, authenticated;

-- The rebuild (nightly via pg_cron; run `select community.refresh();` by
-- hand for an immediate one). CONCURRENTLY keeps the app's reads working
-- during it, but needs an already-filled view — so the first fill after
-- (re)creating them is a plain refresh. The extra work_mem keeps the pair
-- aggregation in memory instead of spilling to disk on the small instance.
create or replace function community.refresh()
returns void
language plpgsql
security definer
set search_path = ''
set work_mem = '64MB'
as $$
begin
  if exists (select 1 from pg_catalog.pg_matviews
             where schemaname = 'community' and matviewname = 'popular'
               and ispopulated) then
    refresh materialized view concurrently community.popular;
  else
    refresh materialized view community.popular;
  end if;

  if exists (select 1 from pg_catalog.pg_matviews
             where schemaname = 'community' and matviewname = 'related'
               and ispopulated) then
    refresh materialized view concurrently community.related;
  else
    refresh materialized view community.related;
  end if;
end;
$$;

revoke all on function community.refresh() from public, anon, authenticated;

-- If this line fails, enable pg_cron once under Database → Extensions
-- (or Integrations → Cron), then re-run the file.
create extension if not exists pg_cron with schema pg_catalog;

-- 21:30 UTC = 03:00 IST. Scheduling under the same name replaces it, so
-- re-running this file never stacks duplicate jobs.
select cron.schedule('community-refresh', '30 21 * * *',
                     'select community.refresh()');

-- The message is kept; only the attached activity goes.
select cron.schedule('feedback-logs-cleanup', '0 22 * * *', $$
  update public.feedback set logs = null
   where logs is not null and created_at < now() - interval '30 days'
$$);
