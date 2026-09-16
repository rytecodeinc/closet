-- Event-targeted Redress (optional event / OOTD attachment on outfit_suggestions).
-- Apply after SUPABASE_OUTFIT_SUGGESTIONS.sql, SUPABASE_EVENTS.sql, SUPABASE_EVENT_PARTICIPANTS.sql.
-- Safe to re-run.

-- ---------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------

ALTER TABLE public.user_profiles
  ADD COLUMN IF NOT EXISTS timezone text;

COMMENT ON COLUMN public.user_profiles.timezone IS
  'IANA timezone for calendar / Redress eligibility (e.g. America/Los_Angeles). Null → UTC.';

ALTER TABLE public.outfit_suggestions
  ADD COLUMN IF NOT EXISTS event_id uuid REFERENCES public.events (id) ON DELETE SET NULL;

ALTER TABLE public.outfit_suggestions
  ADD COLUMN IF NOT EXISTS proposed_date date;

ALTER TABLE public.outfit_suggestions
  ADD COLUMN IF NOT EXISTS target_kind text NOT NULL DEFAULT 'none';

ALTER TABLE public.outfit_suggestions
  ADD COLUMN IF NOT EXISTS accepted_outcome text;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'outfit_suggestions_target_kind_check'
      AND conrelid = 'public.outfit_suggestions'::regclass
  ) THEN
    ALTER TABLE public.outfit_suggestions
      ADD CONSTRAINT outfit_suggestions_target_kind_check
      CHECK (target_kind IN ('none', 'event', 'ootd'));
  END IF;
END $$;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'outfit_suggestions_accepted_outcome_check'
      AND conrelid = 'public.outfit_suggestions'::regclass
  ) THEN
    ALTER TABLE public.outfit_suggestions
      ADD CONSTRAINT outfit_suggestions_accepted_outcome_check
      CHECK (
        accepted_outcome IS NULL
        OR accepted_outcome IN (
          'closet',
          'wearing',
          'replace_wearing',
          'option',
          'ootd',
          'replace_ootd',
          'declined'
        )
      );
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS outfit_suggestions_event_id_idx
  ON public.outfit_suggestions (event_id)
  WHERE event_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS outfit_suggestions_proposed_date_idx
  ON public.outfit_suggestions (recipient_user_id, proposed_date)
  WHERE proposed_date IS NOT NULL;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.recipient_timezone(p_user_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT coalesce(
    nullif(trim(up.timezone), ''),
    'UTC'
  )
  FROM public.user_profiles up
  WHERE up.user_id = p_user_id;
$$;

GRANT EXECUTE ON FUNCTION public.recipient_timezone(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.viewer_is_friend_of(p_other_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT EXISTS (
    SELECT 1
    FROM public.friendships f
    WHERE f.status = 'accepted'
      AND auth.uid() IS NOT NULL
      AND (
        (f.user_id = auth.uid() AND f.friend_user_id = p_other_user_id)
        OR (f.friend_user_id = auth.uid() AND f.user_id = p_other_user_id)
      )
  );
$$;

GRANT EXECUTE ON FUNCTION public.viewer_is_friend_of(uuid) TO authenticated;

-- True when event is soft-deleted / past-ended relative to recipient TZ.
CREATE OR REPLACE FUNCTION public.event_is_upcoming_for_user(
  p_event public.events,
  p_user_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_tz text := public.recipient_timezone(p_user_id);
  v_today date;
  v_end date;
  v_start date;
BEGIN
  IF COALESCE(p_event.is_soft_deleted, false) THEN
    RETURN false;
  END IF;

  BEGIN
    v_today := (timezone(v_tz, now()))::date;
  EXCEPTION WHEN others THEN
    v_today := (timezone('UTC', now()))::date;
  END;

  v_start := CASE
    WHEN p_event.start_date IS NULL THEN NULL
    ELSE (timezone(v_tz, p_event.start_date))::date
  END;
  v_end := CASE
    WHEN p_event.end_date IS NULL THEN v_start
    ELSE (timezone(v_tz, p_event.end_date))::date
  END;

  IF v_end IS NULL AND v_start IS NULL THEN
    RETURN false;
  END IF;

  RETURN coalesce(v_end, v_start) >= v_today;
END;
$$;

GRANT EXECUTE ON FUNCTION public.event_is_upcoming_for_user(public.events, uuid) TO authenticated;

-- Trip-linked day OOTD themes look like ootd:<uuid>
CREATE OR REPLACE FUNCTION public.event_is_trip_linked_day_ootd(p_theme text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE AS
$$
  SELECT COALESCE(p_theme, '') ~* '^ootd:'
$$;

CREATE OR REPLACE FUNCTION public.event_is_outfit_of_the_day(p_theme text, p_name text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE AS
$$
  SELECT
    lower(coalesce(nullif(trim(p_theme), ''), '')) = 'ootd'
    OR lower(coalesce(nullif(trim(p_name), ''), '')) IN ('outfit of the day', 'ootd')
$$;

-- Viewer may see this event on the recipient's profile / Redress sheet (never never).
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

  -- Recipient hosts or is an accepted participant.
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

  -- Private never visible to viewers (including for Redress targeting).
  IF lower(coalesce(p_event.visibility, 'private')) = 'private' THEN
    RETURN false;
  END IF;

  IF lower(p_event.visibility) = 'public' THEN
    RETURN true;
  END IF;

  IF lower(p_event.visibility) = 'friends' THEN
    RETURN public.viewer_is_friend_of(p_recipient_id);
  END IF;

  RETURN false;
END;
$$;

GRANT EXECUTE ON FUNCTION public.viewer_can_see_recipient_event(public.events, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.event_has_wearing_wardrobe(p_event_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT EXISTS (
    SELECT 1 FROM public.event_items ei WHERE ei.event_id = p_event_id
  ) OR EXISTS (
    SELECT 1 FROM public.event_outfits eo WHERE eo.event_id = p_event_id
  );
$$;

GRANT EXECUTE ON FUNCTION public.event_has_wearing_wardrobe(uuid) TO authenticated;

-- Suggester may still manage (view/withdraw) a pending event-targeted suggestion.
CREATE OR REPLACE FUNCTION public.suggester_can_manage_event_target(
  p_suggestion public.outfit_suggestions
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_event public.events;
BEGIN
  IF p_suggestion.target_kind = 'none' OR (
    p_suggestion.event_id IS NULL AND p_suggestion.target_kind <> 'ootd'
  ) THEN
    RETURN true;
  END IF;

  -- OOTD without a concrete event: still manageable (no privacy flip).
  IF p_suggestion.target_kind = 'ootd' AND p_suggestion.event_id IS NULL THEN
    RETURN true;
  END IF;

  IF p_suggestion.event_id IS NULL THEN
    RETURN true;
  END IF;

  SELECT e.* INTO v_event
  FROM public.events e
  WHERE e.id = p_suggestion.event_id;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  RETURN public.viewer_can_see_recipient_event(v_event, p_suggestion.recipient_user_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.suggester_can_manage_event_target(public.outfit_suggestions) TO authenticated;

-- ---------------------------------------------------------------------------
-- List visible upcoming events for Redress sheet / other-user upcoming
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

  -- Synthetic Outfit of the Day row for today (recipient TZ).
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

  -- Synthetic OOTD only for friends (or when a visible OOTD already exists for today).
  IF public.viewer_is_friend_of(p_recipient_id) OR v_existing_ootd_id IS NOT NULL THEN
    RETURN QUERY
    SELECT
      v_existing_ootd_id AS event_id,
      'Outfit of the Day'::text AS name,
      'ootd'::text AS theme,
      CASE
        WHEN v_existing_ootd_id IS NOT NULL THEN (
          SELECT e.visibility FROM public.events e WHERE e.id = v_existing_ootd_id
        )
        ELSE 'friends'::text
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
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_redress_target_events(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- Extend create / update to accept optional event target
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.create_outfit_suggestion(uuid, uuid, text, text, text, text, text);
DROP FUNCTION IF EXISTS public.create_outfit_suggestion(uuid, uuid, text, text, text, text, text, text, text, text);

CREATE OR REPLACE FUNCTION public.create_outfit_suggestion(
  p_suggestion_id uuid,
  p_recipient_id uuid,
  p_proposed_name text,
  p_proposed_notes text,
  p_image_url text,
  p_transformation_json text,
  p_item_ids text,
  p_event_id text DEFAULT NULL,
  p_proposed_date text DEFAULT NULL,
  p_target_kind text DEFAULT 'none'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_suggester uuid := auth.uid();
  v_id uuid := COALESCE(p_suggestion_id, gen_random_uuid());
  v_item_ids uuid[];
  v_item_ids_json jsonb;
  v_transformation_json jsonb;
  v_event_id uuid;
  v_proposed_date date;
  v_target_kind text := lower(coalesce(nullif(trim(p_target_kind), ''), 'none'));
  v_event public.events;
BEGIN
  v_item_ids_json := coalesce(nullif(trim(p_item_ids), ''), '[]')::jsonb;
  IF jsonb_typeof(v_item_ids_json) = 'string' THEN
    v_item_ids_json := (v_item_ids_json #>> '{}')::jsonb;
  END IF;

  v_transformation_json := coalesce(nullif(trim(p_transformation_json), ''), '[]')::jsonb;
  IF jsonb_typeof(v_transformation_json) = 'string' THEN
    v_transformation_json := (v_transformation_json #>> '{}')::jsonb;
  END IF;

  IF v_item_ids_json IS NULL
    OR jsonb_typeof(v_item_ids_json) <> 'array'
    OR jsonb_array_length(v_item_ids_json) = 0 THEN
    RAISE EXCEPTION 'At least one item is required';
  END IF;

  SELECT coalesce(array_agg(value::uuid), '{}')
  INTO v_item_ids
  FROM jsonb_array_elements_text(v_item_ids_json);

  IF COALESCE(array_length(v_item_ids, 1), 0) = 0 THEN
    RAISE EXCEPTION 'At least one item is required';
  END IF;
  IF v_suggester IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF v_suggester = p_recipient_id THEN
    RAISE EXCEPTION 'Cannot suggest an outfit to yourself';
  END IF;

  IF NOT public.redress_item_ids_are_valid(p_recipient_id, v_item_ids) THEN
    RAISE EXCEPTION 'One or more items are not available for Redress';
  END IF;

  IF public.recipient_has_duplicate_outfit(p_recipient_id, v_item_ids) THEN
    RAISE EXCEPTION 'Recipient already has an outfit with these items';
  END IF;

  IF v_target_kind NOT IN ('none', 'event', 'ootd') THEN
    RAISE EXCEPTION 'Invalid target kind';
  END IF;

  v_event_id := NULLIF(trim(p_event_id), '')::uuid;
  BEGIN
    v_proposed_date := NULLIF(trim(p_proposed_date), '')::date;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'Invalid proposed date';
  END;

  IF v_target_kind = 'none' THEN
    v_event_id := NULL;
    v_proposed_date := NULL;
  ELSIF v_target_kind = 'event' THEN
    IF v_event_id IS NULL THEN
      RAISE EXCEPTION 'Event is required';
    END IF;
    SELECT e.* INTO v_event FROM public.events e WHERE e.id = v_event_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Event not found';
    END IF;
    -- Listing is privacy-filtered; send still succeeds if visibility flipped after sheet open.
    IF COALESCE(v_event.is_soft_deleted, false)
      OR public.event_is_trip_linked_day_ootd(v_event.theme)
      OR NOT (
        v_event.user_id = p_recipient_id
        OR EXISTS (
          SELECT 1 FROM public.event_participants ep
          WHERE ep.event_id = v_event.id
            AND ep.user_id = p_recipient_id
            AND ep.status = 'accepted'
        )
      )
    THEN
      RAISE EXCEPTION 'Event is not available for Redress';
    END IF;
    IF v_proposed_date IS NULL AND v_event.start_date IS NOT NULL THEN
      v_proposed_date := (timezone(public.recipient_timezone(p_recipient_id), v_event.start_date))::date;
    END IF;
  ELSIF v_target_kind = 'ootd' THEN
    IF v_proposed_date IS NULL THEN
      BEGIN
        v_proposed_date := (timezone(public.recipient_timezone(p_recipient_id), now()))::date;
      EXCEPTION WHEN others THEN
        v_proposed_date := (timezone('UTC', now()))::date;
      END;
    END IF;
    IF v_event_id IS NOT NULL THEN
      SELECT e.* INTO v_event FROM public.events e WHERE e.id = v_event_id;
      IF NOT FOUND OR COALESCE(v_event.is_soft_deleted, false) THEN
        RAISE EXCEPTION 'Event not found';
      END IF;
    END IF;
  END IF;

  INSERT INTO public.outfit_suggestions (
    id,
    recipient_user_id,
    suggester_user_id,
    status,
    proposed_name,
    proposed_notes,
    image_url,
    transformation_json,
    item_ids,
    event_id,
    proposed_date,
    target_kind
  ) VALUES (
    v_id,
    p_recipient_id,
    v_suggester,
    'pending',
    NULLIF(trim(p_proposed_name), ''),
    NULLIF(trim(p_proposed_notes), ''),
    NULLIF(trim(p_image_url), ''),
    v_transformation_json,
    v_item_ids,
    v_event_id,
    v_proposed_date,
    v_target_kind
  );

  RETURN v_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.create_outfit_suggestion(uuid, uuid, text, text, text, text, text, text, text, text) TO authenticated;

DROP FUNCTION IF EXISTS public.update_pending_outfit_suggestion(uuid, uuid, text, text, text, text, text);
DROP FUNCTION IF EXISTS public.update_pending_outfit_suggestion(uuid, uuid, text, text, text, text, text, text, text, text);

CREATE OR REPLACE FUNCTION public.update_pending_outfit_suggestion(
  p_suggestion_id uuid,
  p_recipient_id uuid,
  p_proposed_name text,
  p_proposed_notes text,
  p_image_url text,
  p_transformation_json text,
  p_item_ids text,
  p_event_id text DEFAULT NULL,
  p_proposed_date text DEFAULT NULL,
  p_target_kind text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_suggester uuid := auth.uid();
  v_item_ids uuid[];
  v_item_ids_json jsonb;
  v_transformation_json jsonb;
  v_updated_id uuid;
  v_existing public.outfit_suggestions;
  v_event_id uuid;
  v_proposed_date date;
  v_target_kind text;
  v_event public.events;
BEGIN
  v_item_ids_json := coalesce(nullif(trim(p_item_ids), ''), '[]')::jsonb;
  IF jsonb_typeof(v_item_ids_json) = 'string' THEN
    v_item_ids_json := (v_item_ids_json #>> '{}')::jsonb;
  END IF;

  v_transformation_json := coalesce(nullif(trim(p_transformation_json), ''), '[]')::jsonb;
  IF jsonb_typeof(v_transformation_json) = 'string' THEN
    v_transformation_json := (v_transformation_json #>> '{}')::jsonb;
  END IF;

  IF v_item_ids_json IS NULL
    OR jsonb_typeof(v_item_ids_json) <> 'array'
    OR jsonb_array_length(v_item_ids_json) = 0 THEN
    RAISE EXCEPTION 'At least one item is required';
  END IF;

  SELECT coalesce(array_agg(value::uuid), '{}')
  INTO v_item_ids
  FROM jsonb_array_elements_text(v_item_ids_json);

  IF COALESCE(array_length(v_item_ids, 1), 0) = 0 THEN
    RAISE EXCEPTION 'At least one item is required';
  END IF;
  IF v_suggester IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF v_suggester = p_recipient_id THEN
    RAISE EXCEPTION 'Cannot suggest an outfit to yourself';
  END IF;

  IF NOT public.redress_item_ids_are_valid(p_recipient_id, v_item_ids) THEN
    RAISE EXCEPTION 'One or more items are not available for Redress';
  END IF;

  IF public.recipient_has_duplicate_outfit(p_recipient_id, v_item_ids) THEN
    RAISE EXCEPTION 'Recipient already has an outfit with these items';
  END IF;

  SELECT s.* INTO v_existing
  FROM public.outfit_suggestions s
  WHERE s.id = p_suggestion_id
    AND s.suggester_user_id = v_suggester
    AND s.recipient_user_id = p_recipient_id
    AND s.status = 'pending';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Suggestion not found or not editable';
  END IF;

  IF NOT public.suggester_can_manage_event_target(v_existing) THEN
    RAISE EXCEPTION 'Suggestion not found or not editable';
  END IF;

  v_target_kind := lower(coalesce(
    nullif(trim(p_target_kind), ''),
    v_existing.target_kind,
    'none'
  ));
  IF v_target_kind NOT IN ('none', 'event', 'ootd') THEN
    RAISE EXCEPTION 'Invalid target kind';
  END IF;

  IF p_event_id IS NULL AND p_target_kind IS NULL THEN
    v_event_id := v_existing.event_id;
  ELSE
    v_event_id := NULLIF(trim(coalesce(p_event_id, '')), '')::uuid;
  END IF;

  IF p_proposed_date IS NULL AND p_target_kind IS NULL THEN
    v_proposed_date := v_existing.proposed_date;
  ELSE
    BEGIN
      v_proposed_date := NULLIF(trim(coalesce(p_proposed_date, '')), '')::date;
    EXCEPTION WHEN others THEN
      RAISE EXCEPTION 'Invalid proposed date';
    END;
  END IF;

  IF v_target_kind = 'none' THEN
    v_event_id := NULL;
    v_proposed_date := NULL;
  ELSIF v_target_kind = 'event' THEN
    IF v_event_id IS NULL THEN
      RAISE EXCEPTION 'Event is required';
    END IF;
    SELECT e.* INTO v_event FROM public.events e WHERE e.id = v_event_id;
    IF NOT FOUND
      OR COALESCE(v_event.is_soft_deleted, false)
      OR NOT (
        v_event.user_id = p_recipient_id
        OR EXISTS (
          SELECT 1 FROM public.event_participants ep
          WHERE ep.event_id = v_event.id
            AND ep.user_id = p_recipient_id
            AND ep.status = 'accepted'
        )
      )
    THEN
      RAISE EXCEPTION 'Event is not available for Redress';
    END IF;
  ELSIF v_target_kind = 'ootd' AND v_event_id IS NOT NULL THEN
    SELECT e.* INTO v_event FROM public.events e WHERE e.id = v_event_id;
    IF FOUND AND COALESCE(v_event.is_soft_deleted, false) THEN
      RAISE EXCEPTION 'Event is not available for Redress';
    END IF;
  END IF;

  UPDATE public.outfit_suggestions
  SET
    proposed_name = NULLIF(trim(p_proposed_name), ''),
    proposed_notes = NULLIF(trim(p_proposed_notes), ''),
    image_url = NULLIF(trim(p_image_url), ''),
    transformation_json = v_transformation_json,
    item_ids = v_item_ids,
    event_id = v_event_id,
    proposed_date = v_proposed_date,
    target_kind = v_target_kind,
    updated_at = now()
  WHERE id = p_suggestion_id
  RETURNING id INTO v_updated_id;

  RETURN v_updated_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_pending_outfit_suggestion(uuid, uuid, text, text, text, text, text, text, text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- Detail / viewer list: include event target; hide unmanageable from suggester
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.get_outfit_suggestion_detail(uuid, uuid, uuid);

CREATE OR REPLACE FUNCTION public.get_outfit_suggestion_detail(
  p_suggestion_id uuid,
  p_recipient_id uuid,
  p_wardrobe_id uuid
)
RETURNS TABLE (
  suggestion_id uuid,
  proposed_name text,
  proposed_notes text,
  image_url text,
  created_at timestamptz,
  item_thumbnails jsonb,
  event_id uuid,
  proposed_date date,
  target_kind text,
  event_name text,
  event_has_wearing_wardrobe boolean,
  suggester_can_manage boolean
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS
$$
  WITH suggestion AS (
    SELECT s.*
    FROM public.outfit_suggestions s
    WHERE s.id = p_suggestion_id
      AND s.recipient_user_id = p_recipient_id
      AND s.status = 'pending'
      AND (s.suggester_user_id = auth.uid() OR s.recipient_user_id = auth.uid())
      AND (
        s.recipient_user_id = auth.uid()
        OR (
          s.suggester_user_id = auth.uid()
          AND public.outfit_suggestion_matches_wardrobe(p_recipient_id, p_wardrobe_id, s.item_ids)
          AND public.suggester_can_manage_event_target(s)
        )
      )
  ),
  ordered_item_ids AS (
    SELECT u.item_id, u.sort_order
    FROM suggestion s
    CROSS JOIN LATERAL (
      SELECT ARRAY(
        SELECT NULLIF(trim(elem->>'itemID'), '')::uuid
        FROM jsonb_array_elements(
          CASE
            WHEN jsonb_typeof(s.transformation_json) = 'array'
              AND jsonb_array_length(s.transformation_json) > 0
            THEN s.transformation_json
            ELSE '[]'::jsonb
          END
        ) AS elem
        WHERE NULLIF(trim(elem->>'itemID'), '') IS NOT NULL
      ) AS transformation_ids
    ) ti
    CROSS JOIN LATERAL unnest(
      CASE
        WHEN COALESCE(array_length(ti.transformation_ids, 1), 0) > 0 THEN ti.transformation_ids
        ELSE s.item_ids
      END
    ) WITH ORDINALITY AS u(item_id, sort_order)
  )
  SELECT
    s.id AS suggestion_id,
    s.proposed_name,
    s.proposed_notes,
    s.image_url,
    s.created_at,
    COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'item_id', i.id,
            'name', i.name,
            'thumbnail_url', COALESCE(
              (
                SELECT COALESCE(p.thumbnail_url, p.image_url)
                FROM item_photos p
                WHERE p.item_id = i.id
                  AND COALESCE(p.is_primary, false) = true
                LIMIT 1
              ),
              (
                SELECT COALESCE(p.thumbnail_url, p.image_url)
                FROM item_photos p
                WHERE p.item_id = i.id
                ORDER BY p.created_at NULLS LAST
                LIMIT 1
              )
            )
          )
          ORDER BY oi.sort_order
        )
        FROM ordered_item_ids oi
        INNER JOIN public.items i ON i.id = oi.item_id
        WHERE COALESCE(i.is_soft_deleted, false) = false
          AND COALESCE(i.is_draft, false) = false
      ),
      '[]'::jsonb
    ) AS item_thumbnails,
    s.event_id,
    s.proposed_date,
    s.target_kind,
    e.name AS event_name,
    CASE
      WHEN s.event_id IS NULL THEN false
      ELSE public.event_has_wearing_wardrobe(s.event_id)
    END AS event_has_wearing_wardrobe,
    CASE
      WHEN s.suggester_user_id = auth.uid() THEN public.suggester_can_manage_event_target(s)
      ELSE true
    END AS suggester_can_manage
  FROM suggestion s
  LEFT JOIN public.events e ON e.id = s.event_id
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.get_outfit_suggestion_detail(uuid, uuid, uuid) TO authenticated;

DROP FUNCTION IF EXISTS public.get_outfit_redress_suggestion_context(uuid);

CREATE OR REPLACE FUNCTION public.get_outfit_redress_suggestion_context(p_suggestion_id uuid)
RETURNS TABLE (
  suggestion_id uuid,
  status text,
  suggester_user_id uuid,
  suggester_username text,
  suggester_display_name text,
  suggester_avatar_url text,
  created_at timestamptz,
  event_id uuid,
  proposed_date date,
  target_kind text,
  event_name text,
  event_has_wearing_wardrobe boolean
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT
    s.id AS suggestion_id,
    s.status,
    s.suggester_user_id,
    up.username AS suggester_username,
    up.display_name AS suggester_display_name,
    up.avatar_url AS suggester_avatar_url,
    s.created_at,
    s.event_id,
    s.proposed_date,
    s.target_kind,
    e.name AS event_name,
    CASE
      WHEN s.event_id IS NULL THEN false
      ELSE public.event_has_wearing_wardrobe(s.event_id)
    END AS event_has_wearing_wardrobe
  FROM public.outfit_suggestions s
  LEFT JOIN public.user_profiles up ON up.user_id = s.suggester_user_id
  LEFT JOIN public.events e ON e.id = s.event_id
  WHERE s.id = p_suggestion_id
    AND s.recipient_user_id = auth.uid()
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.get_outfit_redress_suggestion_context(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_viewer_outfit_suggestions_for_wardrobe(
  p_recipient_id uuid,
  p_wardrobe_id uuid
)
RETURNS TABLE (
  suggestion_id uuid,
  name text,
  image_url text,
  suggester_user_id uuid,
  suggester_username text,
  suggester_display_name text,
  suggester_avatar_url text
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT
    s.id AS suggestion_id,
    s.proposed_name AS name,
    s.image_url,
    s.suggester_user_id,
    up.username AS suggester_username,
    up.display_name AS suggester_display_name,
    up.avatar_url AS suggester_avatar_url
  FROM public.outfit_suggestions s
  LEFT JOIN public.user_profiles up ON up.user_id = s.suggester_user_id
  WHERE s.recipient_user_id = p_recipient_id
    AND s.suggester_user_id = auth.uid()
    AND s.status = 'pending'
    AND public.outfit_suggestion_matches_wardrobe(s.recipient_user_id, p_wardrobe_id, s.item_ids)
    AND public.suggester_can_manage_event_target(s)
  ORDER BY s.created_at DESC NULLS LAST, s.proposed_name;
$$;

GRANT EXECUTE ON FUNCTION public.get_viewer_outfit_suggestions_for_wardrobe(uuid, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- Withdraw: hide when event target no longer visible to suggester
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.withdraw_redress(p_suggestion_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_row public.outfit_suggestions;
BEGIN
  SELECT s.* INTO v_row
  FROM public.outfit_suggestions s
  WHERE s.id = p_suggestion_id
    AND s.suggester_user_id = auth.uid()
    AND s.status = 'pending';

  IF NOT FOUND OR NOT public.suggester_can_manage_event_target(v_row) THEN
    RAISE EXCEPTION 'Suggestion not found or not withdrawable';
  END IF;

  UPDATE public.outfit_suggestions
  SET
    status = 'withdrawn',
    updated_at = now()
  WHERE id = p_suggestion_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.withdraw_redress(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- Respond + notify suggester on accept/decline
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.respond_to_outfit_suggestion(uuid, boolean);
DROP FUNCTION IF EXISTS public.respond_to_outfit_suggestion(uuid, text);
DROP FUNCTION IF EXISTS public.respond_to_outfit_suggestion(uuid, text, text);

CREATE OR REPLACE FUNCTION public.respond_to_outfit_suggestion(
  p_suggestion_id uuid,
  p_accept text,
  p_outcome text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_accept boolean := coalesce(nullif(trim(p_accept), ''), 'false')::boolean;
  v_outcome text := lower(nullif(trim(p_outcome), ''));
  v_row public.outfit_suggestions;
  v_recipient_label text;
BEGIN
  SELECT s.* INTO v_row
  FROM public.outfit_suggestions s
  WHERE s.id = p_suggestion_id
    AND s.recipient_user_id = auth.uid()
    AND s.status = 'pending'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Suggestion not found or not actionable';
  END IF;

  IF v_accept THEN
    IF v_outcome IS NULL THEN
      v_outcome := CASE
        WHEN v_row.target_kind IN ('event', 'ootd') THEN 'wearing'
        ELSE 'closet'
      END;
    END IF;
    IF v_outcome NOT IN (
      'closet', 'wearing', 'replace_wearing', 'option', 'ootd', 'replace_ootd'
    ) THEN
      RAISE EXCEPTION 'Invalid accept outcome';
    END IF;
  ELSE
    v_outcome := 'declined';
  END IF;

  UPDATE public.outfit_suggestions
  SET
    status = CASE WHEN v_accept THEN 'accepted' ELSE 'declined' END,
    accepted_outcome = v_outcome,
    updated_at = now()
  WHERE id = p_suggestion_id;

  SELECT coalesce(
    nullif(trim(up.display_name), ''),
    nullif(trim(up.username), ''),
    'Someone'
  )
  INTO v_recipient_label
  FROM public.user_profiles up
  WHERE up.user_id = auth.uid();

  INSERT INTO public.notifications (user_id, type, title, body, payload)
  VALUES (
    v_row.suggester_user_id,
    CASE WHEN v_accept THEN 'outfit_suggestion_accepted' ELSE 'outfit_suggestion_declined' END,
    v_recipient_label || CASE WHEN v_accept THEN ' accepted your Redress' ELSE ' declined your Redress' END,
    NULL,
    jsonb_build_object(
      'suggestion_id', v_row.id::text,
      'recipient_user_id', auth.uid()::text,
      'outcome', v_outcome,
      'event_id', v_row.event_id::text,
      'proposed_date', v_row.proposed_date::text,
      'target_kind', v_row.target_kind
    )
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.respond_to_outfit_suggestion(uuid, text, text) TO authenticated;

-- Enrich create notification payload with event context.
CREATE OR REPLACE FUNCTION public.notify_outfit_suggestion_created()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_suggester_username text;
  v_suggester_display text;
  v_label text;
  v_event_name text;
BEGIN
  SELECT up.username, up.display_name
  INTO v_suggester_username, v_suggester_display
  FROM public.user_profiles up
  WHERE up.user_id = NEW.suggester_user_id;

  v_label := coalesce(
    nullif(trim(v_suggester_display), ''),
    nullif(trim(v_suggester_username), ''),
    'Someone'
  );

  IF NEW.event_id IS NOT NULL THEN
    SELECT e.name INTO v_event_name FROM public.events e WHERE e.id = NEW.event_id;
  ELSIF NEW.target_kind = 'ootd' THEN
    v_event_name := 'Outfit of the Day';
  END IF;

  INSERT INTO public.notifications (user_id, type, title, body, payload)
  VALUES (
    NEW.recipient_user_id,
    'outfit_suggestion',
    v_label || ' redressed you',
    NULL,
    jsonb_build_object(
      'suggestion_id', NEW.id::text,
      'suggester_user_id', NEW.suggester_user_id::text,
      'image_url', NEW.image_url,
      'event_id', NEW.event_id::text,
      'proposed_date', NEW.proposed_date::text,
      'target_kind', NEW.target_kind,
      'event_name', v_event_name
    )
  );

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS outfit_suggestion_notify_recipient ON public.outfit_suggestions;
CREATE TRIGGER outfit_suggestion_notify_recipient
  AFTER INSERT ON public.outfit_suggestions
  FOR EACH ROW
  EXECUTE FUNCTION public.notify_outfit_suggestion_created();

-- ---------------------------------------------------------------------------
-- Recipient: pending Redress suggestions for one event / OOTD
-- ---------------------------------------------------------------------------

DROP FUNCTION IF EXISTS public.get_recipient_outfit_suggestions_for_event(uuid);

CREATE OR REPLACE FUNCTION public.get_recipient_outfit_suggestions_for_event(
  p_event_id uuid
)
RETURNS TABLE (
  suggestion_id uuid,
  name text,
  image_url text,
  suggester_user_id uuid,
  suggester_username text,
  suggester_display_name text,
  suggester_avatar_url text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public AS
$$
DECLARE
  v_viewer uuid := auth.uid();
  v_event public.events;
  v_tz text;
  v_event_day date;
BEGIN
  IF v_viewer IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  SELECT e.* INTO v_event
  FROM public.events e
  WHERE e.id = p_event_id;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- Only the event owner (Redress recipient) can list submissions.
  IF v_event.user_id IS DISTINCT FROM v_viewer THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  v_tz := public.recipient_timezone(v_viewer);
  BEGIN
    IF v_event.start_date IS NULL THEN
      v_event_day := NULL;
    ELSE
      v_event_day := (timezone(v_tz, v_event.start_date))::date;
    END IF;
  EXCEPTION WHEN others THEN
    v_event_day := (timezone('UTC', v_event.start_date))::date;
  END;

  RETURN QUERY
  SELECT
    s.id AS suggestion_id,
    s.proposed_name AS name,
    s.image_url,
    s.suggester_user_id,
    up.username AS suggester_username,
    up.display_name AS suggester_display_name,
    up.avatar_url AS suggester_avatar_url
  FROM public.outfit_suggestions s
  LEFT JOIN public.user_profiles up ON up.user_id = s.suggester_user_id
  WHERE s.recipient_user_id = v_viewer
    AND s.status = 'pending'
    AND (
      s.event_id = p_event_id
      OR (
        s.target_kind = 'ootd'
        AND public.event_is_outfit_of_the_day(v_event.theme, v_event.name)
        AND v_event_day IS NOT NULL
        AND s.proposed_date IS NOT DISTINCT FROM v_event_day
      )
    )
  ORDER BY s.created_at DESC NULLS LAST, s.proposed_name;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_recipient_outfit_suggestions_for_event(uuid) TO authenticated;
