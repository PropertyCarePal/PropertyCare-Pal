
DO $$
DECLARE
    v_missing text;
    v_count integer;
BEGIN
    -- 1. Verify all 10 invoice tables exist.
    SELECT string_agg(t.table_name, ', ')
    INTO v_missing
    FROM (VALUES
        ('invoice_number_counters'),
        ('invoices'),
        ('invoice_items'),
        ('invoice_payments'),
        ('invoice_credit_applications'),
        ('invoice_activity'),
        ('invoice_attachments'),
        ('recurring_invoice_templates'),
        ('recurring_invoice_template_items'),
        ('recurring_invoice_runs')
    ) AS t(table_name)
    WHERE NOT EXISTS (
        SELECT 1
        FROM information_schema.tables i
        WHERE i.table_schema = 'public'
          AND i.table_name = t.table_name
          AND i.table_type = 'BASE TABLE'
    );

    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'Missing invoice tables: %', v_missing;
    END IF;

    -- 2. Verify RLS is enabled on all 10 invoice tables.
    SELECT count(*)
    INTO v_count
    FROM (VALUES
        ('invoice_number_counters'),
        ('invoices'),
        ('invoice_items'),
        ('invoice_payments'),
        ('invoice_credit_applications'),
        ('invoice_activity'),
        ('invoice_attachments'),
        ('recurring_invoice_templates'),
        ('recurring_invoice_template_items'),
        ('recurring_invoice_runs')
    ) AS t(table_name)
    JOIN pg_class c ON c.relname = t.table_name
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relrowsecurity = true;

    IF v_count <> 10 THEN
        RAISE EXCEPTION 'Expected RLS enabled on 10 invoice tables; found %', v_count;
    END IF;

    -- 3. Verify the invoice balance view exists.
    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.views
        WHERE table_schema = 'public'
          AND table_name = 'invoice_balances'
    ) THEN
        RAISE EXCEPTION 'Missing invoice_balances view';
    END IF;
        -- 3b. Verify the balance view uses invoker permissions.
    IF NOT EXISTS (
        SELECT 1
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'invoice_balances'
          AND c.reloptions @> ARRAY['security_invoker=true']
    ) THEN
        RAISE EXCEPTION 'invoice_balances must use security_invoker=true';
    END IF;
    -- 4. Verify critical organization-scoped foreign keys.
    SELECT string_agg(expected.constraint_name, ', ')
    INTO v_missing
    FROM (VALUES
                    ('work_orders_property_org_fkey'),
        ('invoices_property_org_fkey'),
        ('invoices_work_order_org_fkey'),
        ('invoices_client_org_fkey'),
        ('invoices_vendor_org_fkey'),
        ('invoices_creator_org_fkey'),
        ('invoices_approver_org_fkey'),
        ('invoices_related_invoice_org_fkey'),
        ('invoice_items_invoice_org_fkey'),
        ('invoice_payments_invoice_org_fkey'),
        ('invoice_payments_recorder_org_fkey'),
        ('credit_application_note_org_fkey'),
        ('credit_application_invoice_org_fkey'),
        ('credit_application_user_org_fkey'),
        ('invoice_activity_invoice_org_fkey'),
        ('invoice_activity_user_org_fkey'),
        ('invoice_attachment_invoice_org_fkey'),
        ('invoice_attachment_user_org_fkey'),
        ('recurring_template_property_org_fkey'),
        ('recurring_template_client_org_fkey'),
        ('recurring_template_creator_org_fkey'),
        ('recurring_template_items_org_fkey'),
        ('recurring_run_template_org_fkey'),
        ('recurring_run_invoice_org_fkey')
    ) AS expected(constraint_name)
     WHERE NOT EXISTS (
        SELECT 1
        FROM pg_constraint c
        JOIN pg_namespace n ON n.oid = c.connamespace
        WHERE n.nspname = 'public'
          AND c.conname = expected.constraint_name
          AND c.contype = 'f'
    );

    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'Missing organization-scoped foreign keys: %', v_missing;
    END IF;
    -- 4. Verify required invoice functions.
    SELECT string_agg(f.function_name, ', ')
    INTO v_missing
    FROM (VALUES
        ('assign_invoice_number'),
        ('guard_invoice_item_changes'),
        ('recalculate_invoice_totals'),
        ('validate_invoice_payment'),
        ('validate_invoice_credit_application'),
        ('refresh_invoice_payment_status'),
        ('prevent_invoice_activity_changes'),
        ('protect_invoice_identity'),
        ('prevent_invoice_delete'),
        ('prevent_payment_delete'),
        ('prevent_credit_application_delete'),
        ('validate_invoice_relationships'),
        ('validate_invoice_status'),
        ('log_invoice_activity'),
        ('validate_invoice_attachment_path'),
        ('validate_recurring_invoice_template'),
        ('invoice_is_org_admin'),
        ('invoice_client_can_view'),
        ('generate_recurring_invoice_draft')
    ) AS f(function_name)
    WHERE NOT EXISTS (
        SELECT 1
        FROM pg_proc p
        JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.proname = f.function_name
    );

    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'Missing invoice functions: %', v_missing;
    END IF;

    -- 5. Verify critical invoice triggers.
    SELECT string_agg(t.trigger_name, ', ')
    INTO v_missing
    FROM (VALUES
        ('invoices_activity_log'),
        ('invoice_payments_activity_log'),
        ('invoice_credits_activity_log'),
        ('invoice_attachments_activity_log'),
        ('invoice_activity_immutable'),
        ('invoice_attachments_validate_path'),
        ('recurring_templates_validate_client'),
        ('invoices_validate_status')
    ) AS t(trigger_name)
    WHERE NOT EXISTS (
        SELECT 1
        FROM information_schema.triggers i
        WHERE i.trigger_schema = 'public'
          AND i.trigger_name = t.trigger_name
    );

    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'Missing invoice triggers: %', v_missing;
    END IF;

    -- 6. Verify invoice-related RLS policies.
    SELECT count(*)
    INTO v_count
    FROM pg_policies
    WHERE schemaname = 'public'
      AND (
          tablename LIKE 'invoice%'
          OR tablename LIKE 'recurring_invoice%'
      );

    IF v_count < 32 THEN
        RAISE EXCEPTION 'Expected at least 32 invoice RLS policies; found %', v_count;
    END IF;

    -- 7. Verify private invoice attachment bucket.
    IF NOT EXISTS (
        SELECT 1
        FROM storage.buckets
        WHERE id = 'invoice-attachments'
          AND public = false
    ) THEN
        RAISE EXCEPTION 'Invoice attachment bucket is missing or public';
    END IF;

    -- 8. Verify all ten named Storage policies.
    SELECT string_agg(p.policy_name, ', ')
    INTO v_missing
    FROM (VALUES
        ('invoice_storage_admin_select'),
        ('invoice_storage_client_select'),
        ('invoice_storage_admin_insert'),
        ('invoice_storage_admin_update'),
        ('invoice_storage_admin_delete'),
        ('invoice_storage_invoice_bucket_select_guard'),
        ('invoice_storage_invoice_bucket_insert_guard'),
        ('invoice_storage_invoice_bucket_update_guard'),
        ('invoice_storage_invoice_bucket_delete_guard'),
        ('invoice_storage_invoice_bucket_anon_guard')
    ) AS p(policy_name)
    WHERE NOT EXISTS (
        SELECT 1
        FROM pg_policies
        WHERE schemaname = 'storage'
          AND tablename = 'objects'
          AND policyname = p.policy_name
    );

    IF v_missing IS NOT NULL THEN
        RAISE EXCEPTION 'Missing invoice Storage policies: %', v_missing;
    END IF;

    RAISE NOTICE 'PASS: Invoice tables, RLS, functions, triggers, policies, and Storage checks passed.';
END $$;

-- Print useful verification counts.
SELECT
    'Invoice RLS policies' AS check_name,
    count(*) AS actual_count
FROM pg_policies
WHERE schemaname = 'public'
  AND (tablename LIKE 'invoice%' OR tablename LIKE 'recurring_invoice%');

SELECT
    'Invoice triggers' AS check_name,
    count(*) AS actual_count
FROM information_schema.triggers
WHERE trigger_schema = 'public'
  AND (
      event_object_table LIKE 'invoice%'
      OR event_object_table LIKE 'recurring_invoice%'
  );

SELECT
    'Invoice indexes' AS check_name,
    count(*) AS actual_count
FROM pg_indexes
WHERE schemaname = 'public'
  AND (
      tablename LIKE 'invoice%'
      OR tablename LIKE 'recurring_invoice%'
  );
