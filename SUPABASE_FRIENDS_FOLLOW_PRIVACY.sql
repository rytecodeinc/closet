-- Friends ⇒ Followers invariant + four-level privacy enforcement
-- Run after SUPABASE_FOLLOWS_AND_FRIENDS.sql. Safe to re-run.
--
-- Model lock:
--   Friends ⊂ Followers (accepted friends always have mutual follows)
--   Unfollow while friends is not allowed (remove friend first)
--   Remove Friend can keep follows, or also unfollow
--   Privacy: public | followers | friends | private
--   Redress access follows wardrobe/event visibility (public default; private never)
--   Invite / share access remains Friends-only (see share-invite deferred rule)
--   New wardrobe/event/OOTD defaults: Private (going forward; no backfill)

-- ---------------------------------------------------------------------------
-- 1) Heal + keep mutual follows for every accepted friendship
-- ---------------------------------------------------------------------------

-- One-shot backfill for existing accepted rows missing a follow edge.
INSERT INTO public.follows (follower_id, followee_id)
SELECT f.user_id, f.friend_user_id
FROM public.friends f
WHERE f.status = 'accepted'
  AND f.user_id <> f.friend_user_id
ON CONFLICT DO NOTHING;

INSERT INTO public.follows (follower_id, followee_id)
SELECT f.friend_user_id, f.user_id
FROM public.friends f
WHERE f.status = 'accepted'
  AND f.user_id <> f.friend_user_id
ON CONFLICT DO NOTHING;

-- Client / accept path can call this to recreate missing follows for one pair.
CREATE OR REPLACE FUNCTION public.ensure_friend_follows(p_other_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF p_other_user_id IS NULL OR p_other_user_id = v_me THEN
    RAISE EXCEPTION 'Invalid user';
  END IF;
  IF NOT public.users_are_accepted_friends(v_me, p_other_user_id) THEN
    RETURN;
  END IF;

  INSERT INTO public.follows (follower_id, followee_id)
  VALUES (v_me, p_other_user_id)
  ON CONFLICT DO NOTHING;

  INSERT INTO public.follows (follower_id, followee_id)
  VALUES (p_other_user_id, v_me)
  ON CONFLICT DO NOTHING;
END;
$$;

GRANT EXECUTE ON FUNCTION public.ensure_friend_follows(uuid) TO authenticated;

-- Keep accept trigger (re-assert).
CREATE OR REPLACE FUNCTION public.friends_ensure_mutual_follows_on_accept()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT (OLD.status = 'pending' AND NEW.status = 'accepted') THEN
    RETURN NEW;
  END IF;

  INSERT INTO public.follows (follower_id, followee_id)
  VALUES (NEW.user_id, NEW.friend_user_id)
  ON CONFLICT DO NOTHING;

  INSERT INTO public.follows (follower_id, followee_id)
  VALUES (NEW.friend_user_id, NEW.user_id)
  ON CONFLICT DO NOTHING;

  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2) Block unfollow while accepted friends (Friends ⊂ Followers)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.follows_reject_delete_while_friends()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF public.users_are_accepted_friends(OLD.follower_id, OLD.followee_id) THEN
    RAISE EXCEPTION 'Cannot unfollow while friends; remove friend first';
  END IF;
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS follows_reject_delete_while_friends ON public.follows;
CREATE TRIGGER follows_reject_delete_while_friends
  BEFORE DELETE ON public.follows
  FOR EACH ROW
  EXECUTE FUNCTION public.follows_reject_delete_while_friends();

-- ---------------------------------------------------------------------------
-- 3) remove_friend(also_unfollow) — order: unfriend first, then optional unfollow
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.remove_friend(
  p_other_user_id uuid,
  p_also_unfollow boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_me uuid := auth.uid();
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF p_other_user_id IS NULL OR p_other_user_id = v_me THEN
    RAISE EXCEPTION 'Invalid user';
  END IF;

  DELETE FROM public.friends f
  WHERE f.status = 'accepted'
    AND (
      (f.user_id = v_me AND f.friend_user_id = p_other_user_id)
      OR (f.user_id = p_other_user_id AND f.friend_user_id = v_me)
    );

  IF p_also_unfollow THEN
    -- Friends rows are gone, so unfollow trigger allows these deletes.
    DELETE FROM public.follows fl
    WHERE fl.follower_id = v_me
      AND fl.followee_id = p_other_user_id;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.remove_friend(uuid, boolean) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4) Defaults going forward: Private (no backfill of existing rows)
-- ---------------------------------------------------------------------------

ALTER TABLE public.wardrobes
  ALTER COLUMN visibility SET DEFAULT 'private';

ALTER TABLE public.events
  ALTER COLUMN visibility SET DEFAULT 'private';

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'links' AND column_name = 'visibility'
  ) THEN
    ALTER TABLE public.links
      ALTER COLUMN visibility SET DEFAULT 'private';
  END IF;
END $$;

-- ---------------------------------------------------------------------------
-- 5) Privacy helper — friends also satisfy followers (Friends ⊂ Followers)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.viewer_can_see_owner_visibility(
  p_owner_id uuid,
  p_visibility text
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_owner_id IS NULL THEN false
    WHEN auth.uid() IS NOT NULL AND auth.uid() = p_owner_id THEN true
    WHEN public.viewer_is_blocked_with(p_owner_id) THEN false
    WHEN lower(coalesce(p_visibility, 'private')) = 'public' THEN true
    WHEN lower(p_visibility) = 'followers' THEN
      public.viewer_is_follower_of(p_owner_id)
      OR public.viewer_is_friend_of(p_owner_id)
    WHEN lower(p_visibility) = 'friends' THEN public.viewer_is_friend_of(p_owner_id)
    ELSE false
  END;
$$;

GRANT EXECUTE ON FUNCTION public.viewer_can_see_owner_visibility(uuid, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6) Event visibility helper — four levels (profile / Redress listing filter)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.viewer_can_see_recipient_event(
  p_event public.events,
  p_recipient_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_viewer uuid := auth.uid();
  v_is_recipient_event boolean;
BEGIN
  IF v_viewer IS NULL THEN
    RETURN false;
  END IF;

  IF COALESCE(p_event.is_soft_deleted, false) THEN
    RETURN false;
  END IF;

  IF public.event_is_trip_linked_day_ootd(p_event.theme) THEN
    RETURN false;
  END IF;

  v_is_recipient_event := (
    p_event.user_id = p_recipient_id
    OR EXISTS (
      SELECT 1
      FROM public.event_participants ep
      WHERE ep.event_id = p_event.id
        AND ep.user_id = p_recipient_id
        AND ep.status = 'accepted'
    )
  );
  IF NOT v_is_recipient_event THEN
    RETURN false;
  END IF;

  -- Private never listed for other viewers (Redress / public calendar strips).
  IF lower(coalesce(p_event.visibility, 'private')) = 'private' THEN
    RETURN false;
  END IF;

  RETURN public.viewer_can_see_owner_visibility(p_recipient_id, p_event.visibility);
END;
$$;

GRANT EXECUTE ON FUNCTION public.viewer_can_see_recipient_event(public.events, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7) Redress wardrobes — visibility-based access (public default; private never)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_redress_wardrobes(p_recipient_id uuid)
RETURNS TABLE (
  id uuid,
  name text,
  type text,
  visibility text,
  is_default boolean
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT w.id, w.name, w.type, w.visibility, w.is_default
  FROM public.wardrobes w
  WHERE auth.uid() IS NOT NULL
    AND auth.uid() <> p_recipient_id
    AND NOT public.viewer_is_blocked_with(p_recipient_id)
    AND EXISTS (
      SELECT 1
      FROM public.user_profiles up
      WHERE up.user_id = p_recipient_id
        AND COALESCE(up.allow_outfit_suggestions, true) = true
    )
    AND w.user_id = p_recipient_id
    AND COALESCE(w.is_soft_deleted, false) = false
    AND public.viewer_can_see_owner_visibility(p_recipient_id, w.visibility)
    AND lower(coalesce(w.visibility, 'private')) <> 'private'
  ORDER BY lower(coalesce(w.type, '')), w.is_default DESC, w.name;
$$;

GRANT EXECUTE ON FUNCTION public.get_redress_wardrobes(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_redress_wardrobe_items(p_recipient_id uuid, p_wardrobe_id uuid)
RETURNS TABLE (
  item_id uuid,
  name text,
  thumbnail_url text,
  image_url text
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS
$$
  WITH allowed_wardrobe AS (
    SELECT w.id
    FROM public.wardrobes w
    WHERE auth.uid() IS NOT NULL
      AND auth.uid() <> p_recipient_id
      AND NOT public.viewer_is_blocked_with(p_recipient_id)
      AND EXISTS (
        SELECT 1
        FROM public.user_profiles up
        WHERE up.user_id = p_recipient_id
          AND COALESCE(up.allow_outfit_suggestions, true) = true
      )
      AND w.id = p_wardrobe_id
      AND w.user_id = p_recipient_id
      AND COALESCE(w.is_soft_deleted, false) = false
      AND public.viewer_can_see_owner_visibility(p_recipient_id, w.visibility)
      AND lower(coalesce(w.visibility, 'private')) <> 'private'
  )
  SELECT
    i.id AS item_id,
    i.name,
    COALESCE(
      primary_photo.thumbnail_url,
      primary_photo.image_url,
      any_photo.thumbnail_url,
      any_photo.image_url
    ) AS thumbnail_url,
    COALESCE(primary_photo.image_url, any_photo.image_url) AS image_url
  FROM allowed_wardrobe aw
  INNER JOIN public.item_wardrobes iw ON iw.wardrobe_id = aw.id
  INNER JOIN public.items i ON i.id = iw.item_id
  LEFT JOIN LATERAL (
    SELECT p.thumbnail_url, p.image_url
    FROM public.item_photos p
    WHERE p.item_id = i.id
      AND COALESCE(p.is_primary, false) = true
    ORDER BY p.created_at NULLS LAST
    LIMIT 1
  ) primary_photo ON true
  LEFT JOIN LATERAL (
    SELECT p.thumbnail_url, p.image_url
    FROM public.item_photos p
    WHERE p.item_id = i.id
    ORDER BY COALESCE(p.is_primary, false) DESC, p.created_at NULLS LAST
    LIMIT 1
  ) any_photo ON true
  WHERE i.user_id = p_recipient_id
    AND COALESCE(i.is_soft_deleted, false) = false
    AND COALESCE(i.is_draft, false) = false
  ORDER BY i.created_at DESC NULLS LAST, i.name;
$$;

GRANT EXECUTE ON FUNCTION public.get_redress_wardrobe_items(uuid, uuid) TO authenticated;

-- Redress event targets: visibility filter (public default; private never).
-- DROP required when OUT/return row type changed vs an older deploy.
DROP FUNCTION IF EXISTS public.get_redress_target_events(uuid);

CREATE OR REPLACE FUNCTION public.get_redress_target_events(p_recipient_id uuid)
RETURNS TABLE (
  event_id uuid,
  name text,
  theme text,
  visibility text,
  start_date timestamptz,
  end_date timestamptz,
  has_wearing_wardrobe boolean,
  is_ootd boolean,
  is_synthetic_ootd boolean,
  proposed_date date,
  recipient_timezone text,
  has_viewer_pending_suggestion boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_viewer uuid := auth.uid();
  v_tz text;
  v_today date;
  v_existing_ootd_id uuid;
  v_existing_has_wearing boolean := false;
BEGIN
  IF v_viewer IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;
  IF v_viewer = p_recipient_id THEN
    RAISE EXCEPTION 'Cannot list Redress targets for yourself';
  END IF;

  IF public.viewer_is_blocked_with(p_recipient_id) THEN
    RETURN;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.user_profiles up
    WHERE up.user_id = p_recipient_id
      AND COALESCE(up.allow_outfit_suggestions, true) = true
  ) THEN
    RETURN;
  END IF;

  v_tz := public.recipient_timezone(p_recipient_id);
  BEGIN
    v_today := (timezone(v_tz, now()))::date;
  EXCEPTION WHEN others THEN
    v_tz := 'UTC';
    v_today := (timezone('UTC', now()))::date;
  END;

  RETURN QUERY
  SELECT
    e.id AS event_id,
    e.name,
    e.theme,
    e.visibility,
    e.start_date,
    e.end_date,
    public.event_has_wearing_wardrobe(e.id) AS has_wearing_wardrobe,
    public.event_is_outfit_of_the_day(e.theme, e.name) AS is_ootd,
    false AS is_synthetic_ootd,
    CASE
      WHEN e.start_date IS NULL THEN v_today
      ELSE (timezone(v_tz, e.start_date))::date
    END AS proposed_date,
    v_tz AS recipient_timezone,
    EXISTS (
      SELECT 1
      FROM public.outfit_suggestions s
      WHERE s.suggester_user_id = v_viewer
        AND s.recipient_user_id = p_recipient_id
        AND s.status = 'pending'
        AND (
          (s.event_id IS NOT NULL AND s.event_id = e.id)
          OR (
            public.event_is_outfit_of_the_day(e.theme, e.name)
            AND s.target_kind = 'ootd'
            AND s.proposed_date IS NOT DISTINCT FROM (
              CASE
                WHEN e.start_date IS NULL THEN v_today
                ELSE (timezone(v_tz, e.start_date))::date
              END
            )
          )
        )
    ) AS has_viewer_pending_suggestion
  FROM public.events e
  WHERE public.viewer_can_see_recipient_event(e, p_recipient_id)
    AND public.event_is_upcoming_for_user(e, p_recipient_id)
  ORDER BY e.start_date NULLS LAST, e.name;

  SELECT e.id
  INTO v_existing_ootd_id
  FROM public.events e
  WHERE public.viewer_can_see_recipient_event(e, p_recipient_id)
    AND public.event_is_outfit_of_the_day(e.theme, e.name)
    AND NOT public.event_is_trip_linked_day_ootd(e.theme)
    AND public.event_is_upcoming_for_user(e, p_recipient_id)
    AND (
      CASE
        WHEN e.start_date IS NULL THEN v_today
        ELSE (timezone(v_tz, e.start_date))::date
      END
    ) = v_today
  ORDER BY e.created_at NULLS LAST
  LIMIT 1;

  IF v_existing_ootd_id IS NOT NULL THEN
    v_existing_has_wearing := public.event_has_wearing_wardrobe(v_existing_ootd_id);
  END IF;

  -- Synthetic OOTD row for today (public by default when no existing OOTD).
  RETURN QUERY
  SELECT
    v_existing_ootd_id AS event_id,
    'Outfit of the Day'::text AS name,
    'ootd'::text AS theme,
    CASE
      WHEN v_existing_ootd_id IS NOT NULL THEN (
        SELECT e.visibility FROM public.events e WHERE e.id = v_existing_ootd_id
      )
      ELSE 'public'::text
    END AS visibility,
    (v_today::timestamp AT TIME ZONE v_tz) AS start_date,
    (v_today::timestamp AT TIME ZONE v_tz) AS end_date,
    v_existing_has_wearing AS has_wearing_wardrobe,
    true AS is_ootd,
    true AS is_synthetic_ootd,
    v_today AS proposed_date,
    v_tz AS recipient_timezone,
    EXISTS (
      SELECT 1
      FROM public.outfit_suggestions s
      WHERE s.suggester_user_id = v_viewer
        AND s.recipient_user_id = p_recipient_id
        AND s.status = 'pending'
        AND s.target_kind = 'ootd'
        AND (
          (v_existing_ootd_id IS NOT NULL AND s.event_id = v_existing_ootd_id)
          OR s.proposed_date IS NOT DISTINCT FROM v_today
        )
    ) AS has_viewer_pending_suggestion;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_redress_target_events(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 8) Item detail — followers-aware wardrobe gate
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.get_visible_item_detail(uuid, uuid, uuid);

CREATE OR REPLACE FUNCTION public.get_visible_item_detail(p_user_id uuid, p_item_id uuid, p_wardrobe_id uuid)
RETURNS TABLE (
  item_id uuid,
  name text,
  notes text,
  brand_name text,
  category_name text,
  subcategory_name text,
  size_value text,
  photos jsonb,
  paired_items jsonb,
  outfits jsonb
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT
    i.id AS item_id,
    i.name,
    i.notes,
    b.name AS brand_name,
    c.name AS category_name,
    sc.name AS subcategory_name,
    sz.value AS size_value,
    COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'image_url', p.image_url,
            'thumbnail_url', p.thumbnail_url,
            'type', p.type,
            'is_primary', COALESCE(p.is_primary, false)
          )
          ORDER BY COALESCE(p.is_primary, false) DESC, p.created_at NULLS LAST
        )
        FROM item_photos p
        WHERE p.item_id = i.id
      ),
      '[]'::jsonb
    ) AS photos,
    COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'item_id', pi.id,
            'name', pi.name,
            'thumbnail_url', COALESCE(primary_photo.thumbnail_url, primary_photo.image_url, any_photo.thumbnail_url, any_photo.image_url),
            'image_url', COALESCE(primary_photo.image_url, any_photo.image_url)
          )
          ORDER BY lower(coalesce(pi.name, ''))
        )
        FROM item_pairs ip
        INNER JOIN items pi ON pi.id = ip.paired_item_id
        LEFT JOIN LATERAL (
          SELECT p.thumbnail_url, p.image_url
          FROM item_photos p
          WHERE p.item_id = pi.id
            AND COALESCE(p.is_primary, false) = true
          ORDER BY p.created_at NULLS LAST
          LIMIT 1
        ) primary_photo ON true
        LEFT JOIN LATERAL (
          SELECT p.thumbnail_url, p.image_url
          FROM item_photos p
          WHERE p.item_id = pi.id
          ORDER BY COALESCE(p.is_primary, false) DESC, p.created_at NULLS LAST
          LIMIT 1
        ) any_photo ON true
        WHERE ip.item_id = i.id
          AND pi.user_id = p_user_id
          AND COALESCE(pi.is_soft_deleted, false) = false
          AND COALESCE(pi.is_draft, false) = false
          AND (
            p_user_id = auth.uid()
            OR EXISTS (
              SELECT 1
              FROM item_wardrobes iw2
              INNER JOIN wardrobes w2 ON w2.id = iw2.wardrobe_id
              WHERE iw2.item_id = pi.id
                AND w2.user_id = p_user_id
                AND COALESCE(w2.is_soft_deleted, false) = false
                AND public.viewer_can_see_owner_visibility(p_user_id, w2.visibility)
            )
          )
      ),
      '[]'::jsonb
    ) AS paired_items,
    COALESCE(
      (
        CASE
          WHEN p_user_id = auth.uid() THEN (
            SELECT jsonb_agg(
              jsonb_build_object(
                'outfit_id', o.id,
                'name', o.name,
                'image_url', o.image_url,
                'worn_image_url', o.worn_image_url
              )
              ORDER BY o.created_at DESC NULLS LAST, lower(coalesce(o.name, ''))
            )
            FROM outfits o
            INNER JOIN outfit_items oi ON oi.outfit_id = o.id AND oi.item_id = i.id
            WHERE o.user_id = p_user_id
              AND COALESCE(o.is_soft_deleted, false) = false
              AND COALESCE(o.is_draft, false) = false
          )
          ELSE (
            SELECT jsonb_agg(
              jsonb_build_object(
                'outfit_id', vo.outfit_id,
                'name', vo.name,
                'image_url', vo.image_url,
                'worn_image_url', vo.worn_image_url
              )
              ORDER BY lower(coalesce(vo.name, ''))
            )
            FROM get_visible_wardrobe_outfits(p_user_id, p_wardrobe_id) vo
            WHERE EXISTS (
              SELECT 1
              FROM outfit_items oi
              WHERE oi.outfit_id = vo.outfit_id
                AND oi.item_id = i.id
            )
          )
        END
      ),
      '[]'::jsonb
    ) AS outfits
  FROM items i
  LEFT JOIN brands b ON b.id = i.brand_id
  LEFT JOIN categories c ON c.id = i.category_id
  LEFT JOIN subcategories sc ON sc.id = i.subcategory_id
  LEFT JOIN sizes sz ON sz.id = i.size_id
  WHERE i.id = p_item_id
    AND i.user_id = p_user_id
    AND COALESCE(i.is_soft_deleted, false) = false
    AND COALESCE(i.is_draft, false) = false
    AND EXISTS (
      SELECT 1
      FROM item_wardrobes iw
      INNER JOIN wardrobes w ON w.id = iw.wardrobe_id
      WHERE iw.item_id = i.id
        AND w.user_id = p_user_id
        AND COALESCE(w.is_soft_deleted, false) = false
        AND public.viewer_can_see_owner_visibility(p_user_id, w.visibility)
    )
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.get_visible_item_detail(uuid, uuid, uuid) TO authenticated;

COMMENT ON FUNCTION public.ensure_friend_follows(uuid) IS
  'Recreates mutual follows when an accepted friendship is missing follow edges.';
COMMENT ON FUNCTION public.remove_friend(uuid, boolean) IS
  'Removes accepted friendship; optional p_also_unfollow deletes viewer→other follow after unfriend.';
COMMENT ON TRIGGER follows_reject_delete_while_friends ON public.follows IS
  'Friends ⊂ Followers: cannot delete a follow while an accepted friendship exists.';
