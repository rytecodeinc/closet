-- Redress access follows wardrobe / event visibility (not Friends-only).
-- Run after SUPABASE_FRIENDS_FOLLOW_PRIVACY.sql (and blocks helpers). Safe to re-run.
--
-- Rules:
--   public     → any authenticated viewer (not blocked)
--   followers  → followers + friends
--   friends    → accepted friends
--   private    → never listed for Redress
-- Opt-out: user_profiles.allow_outfit_suggestions = false

-- ---------------------------------------------------------------------------
-- Wardrobes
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

-- ---------------------------------------------------------------------------
-- Item validation used by create_outfit_suggestion
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.redress_item_ids_are_valid(
  p_recipient_id uuid,
  p_item_ids uuid[]
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public AS
$$
  WITH allowed_wardrobe_ids AS (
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
      AND w.user_id = p_recipient_id
      AND COALESCE(w.is_soft_deleted, false) = false
      AND public.viewer_can_see_owner_visibility(p_recipient_id, w.visibility)
      AND lower(coalesce(w.visibility, 'private')) <> 'private'
  ),
  requested_items AS (
    SELECT unnest(p_item_ids) AS item_id
  )
  SELECT
    COALESCE(array_length(p_item_ids, 1), 0) > 0
    AND NOT EXISTS (
      SELECT 1
      FROM requested_items ri
      LEFT JOIN public.items i ON i.id = ri.item_id
      WHERE i.id IS NULL
        OR i.user_id <> p_recipient_id
        OR COALESCE(i.is_soft_deleted, false) = true
        OR COALESCE(i.is_draft, false) = true
        OR NOT EXISTS (
          SELECT 1
          FROM public.item_wardrobes iw
          INNER JOIN allowed_wardrobe_ids aw ON aw.id = iw.wardrobe_id
          WHERE iw.item_id = i.id
        )
    );
$$;

GRANT EXECUTE ON FUNCTION public.redress_item_ids_are_valid(uuid, uuid[]) TO authenticated;

-- ---------------------------------------------------------------------------
-- Event targets
-- ---------------------------------------------------------------------------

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

  -- Synthetic OOTD: public by default when no existing OOTD for today.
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
