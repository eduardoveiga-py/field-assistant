-- Keep-alive leve para prevenir auto-pausa do Supabase Free Tier (janela de 7 dias).
-- Usa SECURITY INVOKER e lê apenas pg_catalog (sem acesso a tabelas de usuários).

CREATE OR REPLACE FUNCTION public.keepalive_ping()
RETURNS jsonb
LANGUAGE sql
VOLATILE
SECURITY INVOKER
SET search_path = pg_catalog, public
AS $$
    SELECT pg_catalog.jsonb_build_object(
        'ok', true,
        'checked_at', pg_catalog.timezone('UTC', pg_catalog.now()),
        'pg_ready', EXISTS(
            SELECT 1
            FROM pg_catalog.pg_namespace
            WHERE nspname = 'public'
        )
    );
$$;

REVOKE ALL ON FUNCTION public.keepalive_ping() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.keepalive_ping() TO anon, authenticated;
