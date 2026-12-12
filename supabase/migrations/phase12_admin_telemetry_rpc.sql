-- ==============================================================================
-- Ledgio — Phase 12: Admin Telemetry Aggregation RPC
-- ==============================================================================
-- Fixes three client-side telemetry bugs in the Admin "App Growth & Telemetry" card:
-- 1. app_launch count & platform breakdown were capped at 1,000 rows by PostgREST.
-- 2. profiles count always returned 1 because RLS restricts SELECT to auth.uid() = id.
-- 3. Aggregates installs, 90-day sessions, standalone ratio, platform breakdown,
--    and total registered accounts server-side in one round-trip.
--
-- Security:
-- - SECURITY DEFINER so it can count public.profiles without exposing any user rows/emails.
-- - Enforces strict Admin UUID check (same UUID as phase5c_analytics_rls.sql).
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.get_admin_telemetry_stats()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_admin_uid constant uuid := '583ea03b-2246-482f-8a92-670c5c0b7c4f'::uuid;
  v_total_installs bigint := 0;
  v_total_launches bigint := 0;
  v_standalone_launches bigint := 0;
  v_total_accounts bigint := 0;
  v_platforms jsonb := '[]'::jsonb;
BEGIN
  IF auth.uid() IS DISTINCT FROM v_admin_uid THEN
    RAISE EXCEPTION 'Unauthorized: admin access required' USING ERRCODE = '42501';
  END IF;

  SELECT COUNT(*)
  INTO v_total_installs
  FROM public.app_analytics
  WHERE event_type = 'app_install';

  SELECT
    COUNT(*),
    COUNT(*) FILTER (WHERE display_mode = 'standalone')
  INTO v_total_launches, v_standalone_launches
  FROM public.app_analytics
  WHERE event_type = 'app_launch'
    AND created_at >= date_trunc('month', now());

  SELECT COUNT(*)
  INTO v_total_accounts
  FROM public.profiles;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object('platform', p.platform_name, 'count', p.cnt)
      ORDER BY p.cnt DESC, p.platform_name ASC
    ),
    '[]'::jsonb
  )
  INTO v_platforms
  FROM (
    SELECT
      COALESCE(NULLIF(BTRIM(platform), ''), 'Other') AS platform_name,
      COUNT(*) AS cnt
    FROM public.app_analytics
    WHERE event_type = 'app_launch'
      AND created_at >= date_trunc('month', now())
    GROUP BY 1
  ) p;

  RETURN jsonb_build_object(
    'total_installs', v_total_installs,
    'total_launches', v_total_launches,
    'standalone_launches', v_standalone_launches,
    'total_accounts', v_total_accounts,
    'platforms', v_platforms
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_telemetry_stats() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_admin_telemetry_stats() TO authenticated;
