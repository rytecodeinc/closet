-- Include outfit canvas transforms on visible / Redress outfit detail RPCs.
-- DROP required: return row type gains transformation_json.
-- Safe to re-run.

DROP FUNCTION IF EXISTS public.get_visible_outfit_detail(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public.get_redress_outfit_detail(uuid, uuid, uuid);

-- ---------------------------------------------------------------------------
-- Visible outfit detail (profile / read-only)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_visible_outfit_detail(
  p_user_id uuid,
  p_outfit_id uuid,
  p_wardrobe_id uuid
)
RETURNS TABLE (
  outfit_id uuid,
  name text,
  notes text,
  image_url text,
  worn_image_url text,
  created_at timestamptz,
  item_thumbnails jsonb,
  transformation_json jsonb
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT
    o.id AS outfit_id,
    o.name,
    o.notes,
    o.image_url,
    o.worn_image_url,
    o.created_at,
    COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'item_id', i.id,
            'name', i.name,
            'thumbnail_url', COALESCE(
              (
                SELECT COALESCE(p.thumbnail_url, p.image_url)
                FROM public.item_photos p
                WHERE p.item_id = i.id
                  AND COALESCE(p.is_primary, false) = true
                LIMIT 1
              ),
              (
                SELECT COALESCE(p.thumbnail_url, p.image_url)
                FROM public.item_photos p
                WHERE p.item_id = i.id
                ORDER BY p.created_at NULLS LAST
                LIMIT 1
              )
            )
          )
          ORDER BY oi.item_id
        )
        FROM public.outfit_items oi
        INNER JOIN public.items i ON i.id = oi.item_id
        WHERE oi.outfit_id = o.id
          AND COALESCE(i.is_soft_deleted, false) = false
          AND COALESCE(i.is_draft, false) = false
      ),
      '[]'::jsonb
    ) AS item_thumbnails,
    CASE
      WHEN o.transformation_json IS NULL THEN '[]'::jsonb
      WHEN jsonb_typeof(o.transformation_json::jsonb) = 'array' THEN o.transformation_json::jsonb
      WHEN jsonb_typeof(o.transformation_json::jsonb) = 'string' THEN
        COALESCE((o.transformation_json::jsonb #>> '{}')::jsonb, '[]'::jsonb)
      ELSE '[]'::jsonb
    END AS transformation_json
  FROM public.outfits o
  WHERE o.id = p_outfit_id
    AND o.user_id = p_user_id
    AND COALESCE(o.is_soft_deleted, false) = false
    AND COALESCE(o.is_draft, false) = false
    AND (
      EXISTS (
        SELECT 1
        FROM public.get_visible_wardrobe_outfits(p_user_id, p_wardrobe_id) vis
        WHERE vis.outfit_id = o.id
      )
      OR (
        p_user_id = auth.uid()
        AND EXISTS (
          SELECT 1
          FROM public.wardrobes w
          WHERE w.id = p_wardrobe_id
            AND w.user_id = p_user_id
            AND COALESCE(w.is_soft_deleted, false) = false
        )
      )
    )
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.get_visible_outfit_detail(uuid, uuid, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- Redress outfit detail (friends / visibility-aware wardrobe gate)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_redress_outfit_detail(
  p_recipient_id uuid,
  p_outfit_id uuid,
  p_wardrobe_id uuid
)
RETURNS TABLE (
  outfit_id uuid,
  name text,
  notes text,
  image_url text,
  worn_image_url text,
  created_at timestamptz,
  item_thumbnails jsonb,
  transformation_json jsonb
)
LANGUAGE sql
SECURITY DEFINER
SET search_path = public AS
$$
  SELECT
    o.id AS outfit_id,
    o.name,
    o.notes,
    o.image_url,
    o.worn_image_url,
    o.created_at,
    COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'item_id', i.id,
            'name', i.name,
            'thumbnail_url', COALESCE(
              (
                SELECT COALESCE(p.thumbnail_url, p.image_url)
                FROM public.item_photos p
                WHERE p.item_id = i.id
                  AND COALESCE(p.is_primary, false) = true
                LIMIT 1
              ),
              (
                SELECT COALESCE(p.thumbnail_url, p.image_url)
                FROM public.item_photos p
                WHERE p.item_id = i.id
                ORDER BY p.created_at NULLS LAST
                LIMIT 1
              )
            )
          )
          ORDER BY oi.item_id
        )
        FROM public.outfit_items oi
        INNER JOIN public.items i ON i.id = oi.item_id
        WHERE oi.outfit_id = o.id
          AND COALESCE(i.is_soft_deleted, false) = false
          AND COALESCE(i.is_draft, false) = false
      ),
      '[]'::jsonb
    ) AS item_thumbnails,
    CASE
      WHEN o.transformation_json IS NULL THEN '[]'::jsonb
      WHEN jsonb_typeof(o.transformation_json::jsonb) = 'array' THEN o.transformation_json::jsonb
      WHEN jsonb_typeof(o.transformation_json::jsonb) = 'string' THEN
        COALESCE((o.transformation_json::jsonb #>> '{}')::jsonb, '[]'::jsonb)
      ELSE '[]'::jsonb
    END AS transformation_json
  FROM public.outfits o
  WHERE o.id = p_outfit_id
    AND o.user_id = p_recipient_id
    AND COALESCE(o.is_soft_deleted, false) = false
    AND COALESCE(o.is_draft, false) = false
    AND EXISTS (
      SELECT 1
      FROM public.get_redress_wardrobes(p_recipient_id) rw
      WHERE rw.id = p_wardrobe_id
    )
    AND public.outfit_suggestion_matches_wardrobe(
      p_recipient_id,
      p_wardrobe_id,
      public.outfit_active_item_ids(o.id, p_recipient_id)
    )
  LIMIT 1;
$$;

GRANT EXECUTE ON FUNCTION public.get_redress_outfit_detail(uuid, uuid, uuid) TO authenticated;
