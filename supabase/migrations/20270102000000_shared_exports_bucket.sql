-- ============================================================================
-- Supabase Schema Migration: Bucket Privado para Links de Compartilhamento ZIP
-- Migration Version: 20270102000000_shared_exports_bucket.sql
-- Description:
--   Cria bucket privado `shared_exports` (public = false) com RLS estrita por
--   `auth.uid()` para links assinados somente-leitura (`createSignedUrl`) e
--   revogação imediata (`storage.remove`) de ZIPs de Contas (S-27b).
-- ============================================================================

INSERT INTO storage.buckets (id, name, public)
VALUES ('shared_exports', 'shared_exports', false)
ON CONFLICT (id) DO UPDATE SET public = false;

DROP POLICY IF EXISTS "Users can access their own shared_exports storage objects" ON storage.objects;
CREATE POLICY "Users can access their own shared_exports storage objects"
    ON storage.objects
    FOR ALL
    TO authenticated
    USING (
        bucket_id = 'shared_exports'
        AND (
            (storage.foldername(name))[1] = (select auth.uid())::text
            OR owner = (select auth.uid())
        )
    )
    WITH CHECK (
        bucket_id = 'shared_exports'
        AND (storage.foldername(name))[1] = (select auth.uid())::text
    );
