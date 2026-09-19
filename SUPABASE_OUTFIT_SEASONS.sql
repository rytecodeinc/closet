-- Migration: outfit ↔ season many-to-many (mirrors item_seasons / outfit_tags)
-- Run in Supabase SQL editor after backups.
--
-- Matches app sync:
--   outfit_seasons: outfit_id, season_id

CREATE TABLE IF NOT EXISTS public.outfit_seasons (
    outfit_id uuid NOT NULL REFERENCES public.outfits(id) ON DELETE CASCADE,
    season_id uuid NOT NULL REFERENCES public.seasons(id) ON DELETE CASCADE,
    PRIMARY KEY (outfit_id, season_id)
);

CREATE INDEX IF NOT EXISTS outfit_seasons_outfit_id_idx
    ON public.outfit_seasons (outfit_id);

CREATE INDEX IF NOT EXISTS outfit_seasons_season_id_idx
    ON public.outfit_seasons (season_id);

COMMENT ON TABLE public.outfit_seasons IS 'Outfit ↔ season junction (multi-select seasons on outfits).';

ALTER TABLE public.outfit_seasons ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can manage own outfit seasons" ON public.outfit_seasons;
CREATE POLICY "Users can manage own outfit seasons"
ON public.outfit_seasons FOR ALL
USING (
    EXISTS (
        SELECT 1 FROM public.outfits
        WHERE outfits.id = outfit_seasons.outfit_id
        AND outfits.user_id::text = auth.uid()::text
    )
)
WITH CHECK (
    EXISTS (
        SELECT 1 FROM public.outfits
        WHERE outfits.id = outfit_seasons.outfit_id
        AND outfits.user_id::text = auth.uid()::text
    )
);
