-- Event wardrobe options (alternate looks per event / trip-day OOTD).
-- Apply in Supabase SQL editor after SUPABASE_EVENTS.sql.
-- Local Core Data: EventWardrobeOption. Cloud sync wiring may lag the UI — see deferred rule.

CREATE TABLE IF NOT EXISTS public.event_wardrobe_options (
    id UUID PRIMARY KEY,
    event_id UUID NOT NULL REFERENCES public.events (id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES auth.users (id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    is_soft_deleted BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS event_wardrobe_options_event_id_idx
    ON public.event_wardrobe_options (event_id);
CREATE INDEX IF NOT EXISTS event_wardrobe_options_user_id_idx
    ON public.event_wardrobe_options (user_id);

CREATE TABLE IF NOT EXISTS public.event_wardrobe_option_items (
    option_id UUID NOT NULL REFERENCES public.event_wardrobe_options (id) ON DELETE CASCADE,
    item_id UUID NOT NULL REFERENCES public.items (id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (option_id, item_id)
);

CREATE INDEX IF NOT EXISTS event_wardrobe_option_items_item_id_idx
    ON public.event_wardrobe_option_items (item_id);

CREATE TABLE IF NOT EXISTS public.event_wardrobe_option_outfits (
    option_id UUID NOT NULL REFERENCES public.event_wardrobe_options (id) ON DELETE CASCADE,
    outfit_id UUID NOT NULL REFERENCES public.outfits (id) ON DELETE CASCADE,
    PRIMARY KEY (option_id, outfit_id)
);

CREATE INDEX IF NOT EXISTS event_wardrobe_option_outfits_outfit_id_idx
    ON public.event_wardrobe_option_outfits (outfit_id);

ALTER TABLE public.event_wardrobe_options ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.event_wardrobe_option_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.event_wardrobe_option_outfits ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own event wardrobe options" ON public.event_wardrobe_options;
CREATE POLICY "Users manage own event wardrobe options"
ON public.event_wardrobe_options FOR ALL
USING (user_id::text = auth.uid()::text)
WITH CHECK (user_id::text = auth.uid()::text);

DROP POLICY IF EXISTS "Users manage own event wardrobe option items" ON public.event_wardrobe_option_items;
CREATE POLICY "Users manage own event wardrobe option items"
ON public.event_wardrobe_option_items FOR ALL
USING (
    EXISTS (
        SELECT 1 FROM public.event_wardrobe_options o
        WHERE o.id = event_wardrobe_option_items.option_id
          AND o.user_id::text = auth.uid()::text
    )
)
WITH CHECK (
    EXISTS (
        SELECT 1 FROM public.event_wardrobe_options o
        WHERE o.id = event_wardrobe_option_items.option_id
          AND o.user_id::text = auth.uid()::text
    )
);

DROP POLICY IF EXISTS "Users manage own event wardrobe option outfits" ON public.event_wardrobe_option_outfits;
CREATE POLICY "Users manage own event wardrobe option outfits"
ON public.event_wardrobe_option_outfits FOR ALL
USING (
    EXISTS (
        SELECT 1 FROM public.event_wardrobe_options o
        WHERE o.id = event_wardrobe_option_outfits.option_id
          AND o.user_id::text = auth.uid()::text
    )
)
WITH CHECK (
    EXISTS (
        SELECT 1 FROM public.event_wardrobe_options o
        WHERE o.id = event_wardrobe_option_outfits.option_id
          AND o.user_id::text = auth.uid()::text
    )
);
