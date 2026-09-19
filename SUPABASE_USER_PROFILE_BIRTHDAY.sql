-- Migration: Add birthday (date of birth) to user_profiles
-- Private profile field — not exposed on public profile RPCs.

ALTER TABLE public.user_profiles
ADD COLUMN IF NOT EXISTS birthday date;

COMMENT ON COLUMN public.user_profiles.birthday IS 'User date of birth (private; Edit Profile).';
