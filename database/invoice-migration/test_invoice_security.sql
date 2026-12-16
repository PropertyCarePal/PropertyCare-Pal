-- PropertyCare Pal
-- Runtime Security Test: Invoice RLS and private Storage access
-- Uses real authenticated/anon database roles.
-- All fixture data is rolled back at the end.

BEGIN;

-- ------------------------------------------------------------
-- 1. Create isolated organizations, users, properties and links.
-- ------------------------------------------------------------

INSERT INTO public.organizations (id, name)
VALUES
(
    '10000000-0000-0000-0000-000000000001',
    'Invoice Security Test Organization A'
),
(
    '10000000-0000-0000-0000-000000000002',
    'Invoice Security Test Organization B'
);

INSERT INTO auth.users (
    id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    is_sso_user, is_anonymous
)
VALUES
(
    '20000000-0000-0000-0000-000000000001',
    'authenticated', 'authenticated', 'security-admin-a@example.invalid',
    '', now(), '{}'::jsonb, '{}'::jsonb, now(), now(), false, false
),
(
    '20000000-0000-0000-0000-000000000002',
    'authenticated', 'authenticated', 'security-client-a@example.invalid',
    '', now(), '{}'::jsonb, '{}'::jsonb, now(), now(), false, false
),
(
    '20000000-0000-0000-0000-000000000003',
    'authenticated', 'authenticated', 'security-unassigned-a@example.invalid',
    '', now(), '{}'::jsonb, '{}'::jsonb, now(), now(), false, false
),
(
    '20000000-0000-0000-0000-000000000004',
    'authenticated', 'authenticated', 'security-admin-b@example.invalid',
    '', now(), '{}'::jsonb, '{}'::jsonb, now(), now(), false, false
);

INSERT INTO public.profiles (
    id, organization_id, full_name, role
)
VALUES
(
    '20000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000001',
    'Security Test Admin A', 'Admin'
),
(
    '20000000-0000-0000-0000-000000000002',
    '10000000-0000-0000-0000-000000000001',
    'Security Test Client A', 'Client'
),
(
    '20000000-0000-0000-0000-000000000003',
    '10000000-0000-0000-0000-000000000001',
    'Security Test Unassigned Client A', 'Client'
),
(
    '20000000-0000-0000-0000-000000000004',
    '10000000-0000-0000-0000-000000000002',
    'Security Test Admin B', 'Admin'
);

INSERT INTO public.properties (
    id, organization_id, name
)
VALUES
(
    '30000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000001',
    'Security Test Property A'
),
(
    '30000000-0000-0000-0000-000000000002',
    '10000000-0000-0000-0000-000000000002',
    'Security Test Property B'
);

-- Only Client A is linked to Property A.
INSERT INTO public.client_properties (
    organization_id, profile_id, property_id, role
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000002',
    '30000000-0000-0000-0000-000000000001',
    'owner'
);
-- ------------------------------------------------------------
-- Create a vendor invoice and related records.
-- Clients must never see vendor invoice data.
-- ------------------------------------------------------------

INSERT INTO public.vendors (
    id, organization_id, company_name
)
VALUES (
    '50000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000001',
    'Security Test Vendor'
);

INSERT INTO public.invoices (
    id, organization_id, direction,
    vendor_id, vendor_name, created_by
)
VALUES (
    '40000000-0000-0000-0000-000000000005',
    '10000000-0000-0000-0000-000000000001',
    'vendor',
    '50000000-0000-0000-0000-000000000001',
    'Security Test Vendor',
    '20000000-0000-0000-0000-000000000001'
);

INSERT INTO public.invoice_items (
    organization_id, invoice_id, description,
    quantity, unit_price, tax_rate
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000005',
    'Security test vendor service',
    1, 150.00, 0
);

INSERT INTO public.invoice_attachments (
    organization_id, invoice_id, file_name,
    storage_path, content_type, file_size, uploaded_by
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000005',
    'security-test-vendor-invoice.pdf',
    '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000005/security-test-vendor-invoice.pdf',
    'application/pdf',
    1024,
    '20000000-0000-0000-0000-000000000001'
);

INSERT INTO storage.objects (bucket_id, name)
VALUES (
    'invoice-attachments',
    '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000005/security-test-vendor-invoice.pdf'
);
-- ------------------------------------------------------------
-- 2. Create an issued customer invoice with real related rows.
-- ------------------------------------------------------------

INSERT INTO public.invoices (
    id, organization_id, direction, property_id,
    client_profile_id, billing_name, created_by
)
VALUES (
    '40000000-0000-0000-0000-000000000001',
    '10000000-0000-0000-0000-000000000001',
    'customer',
    '30000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000002',
    'Security Test Client A',
    '20000000-0000-0000-0000-000000000001'
);

INSERT INTO public.invoice_items (
    organization_id, invoice_id, description,
    quantity, unit_price, tax_rate
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000001',
    'Security test service',
    2, 100.00, 0
);

UPDATE public.invoices
SET status = 'sent'
WHERE id = '40000000-0000-0000-0000-000000000001';
-- A payment cannot be inserted directly as void.
DO $$
DECLARE
    v_rejected boolean := false;
BEGIN
    BEGIN
        INSERT INTO public.invoice_payments (
            organization_id, invoice_id, payment_type,
            amount, payment_method, status, void_reason, recorded_by
        )
        VALUES (
            '10000000-0000-0000-0000-000000000001',
            '40000000-0000-0000-0000-000000000001',
            'received', 1.00, 'test', 'void',
            'Direct void insert regression test',
            '20000000-0000-0000-0000-000000000001'
        );
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM = 'A payment must be recorded before it can be voided.' THEN
            v_rejected := true;
        ELSE
            RAISE;
        END IF;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION 'Security test failed: direct void payment insert was accepted.';
    END IF;
END;
$$;
-- A partial payment creates a real payment-history row.
INSERT INTO public.invoice_payments (
    organization_id, invoice_id, payment_type,
    amount, payment_method, recorded_by
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000001',
    'received', 25.00, 'test',
    '20000000-0000-0000-0000-000000000001'
);

-- Create and issue a credit note linked to the customer invoice.
INSERT INTO public.invoices (
    id, organization_id, direction, document_type,
    property_id, client_profile_id, billing_name,
    related_invoice_id, created_by
)
VALUES (
    '40000000-0000-0000-0000-000000000004',
    '10000000-0000-0000-0000-000000000001',
    'customer', 'credit_note',
    '30000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000002',
    'Security Test Client A',
    '40000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000001'
);

INSERT INTO public.invoice_items (
    organization_id, invoice_id, description,
    quantity, unit_price, tax_rate
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000004',
    'Security test credit',
    1, 50.00, 0
);

UPDATE public.invoices
SET status = 'sent'
WHERE id = '40000000-0000-0000-0000-000000000004';
-- A credit application cannot be inserted directly as void.
DO $$
DECLARE
    v_rejected boolean := false;
BEGIN
    BEGIN
        INSERT INTO public.invoice_credit_applications (
            organization_id, credit_note_id, invoice_id,
            amount, status, void_reason
        )
        VALUES (
            '10000000-0000-0000-0000-000000000001',
            '40000000-0000-0000-0000-000000000004',
            '40000000-0000-0000-0000-000000000001',
            1.00, 'void',
            'Direct void credit application regression test'
        );
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM = 'A credit application must be applied before it can be voided.' THEN
            v_rejected := true;
        ELSE
            RAISE;
        END IF;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION 'Security test failed: direct void credit application insert was accepted.';
    END IF;
END;
$$;
INSERT INTO public.invoice_credit_applications (
    organization_id, credit_note_id, invoice_id, amount
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000004',
    '40000000-0000-0000-0000-000000000001',
    20.00
);

-- A draft invoice must not be visible to the client.
INSERT INTO public.invoices (
    id, organization_id, direction, property_id,
    client_profile_id, billing_name, created_by
)
VALUES (
    '40000000-0000-0000-0000-000000000002',
    '10000000-0000-0000-0000-000000000001',
    'customer',
    '30000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000002',
    'Security Test Draft Client',
    '20000000-0000-0000-0000-000000000001'
);
-- An approved invoice must not be visible to the client.
INSERT INTO public.invoices (
    id, organization_id, direction, property_id,
    client_profile_id, billing_name, created_by
)
VALUES (
    '40000000-0000-0000-0000-000000000006',
    '10000000-0000-0000-0000-000000000001',
    'customer',
    '30000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000002',
    'Security Test Approved Client',
    '20000000-0000-0000-0000-000000000001'
);

INSERT INTO public.invoice_items (
    organization_id, invoice_id, description,
    quantity, unit_price, tax_rate
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000006',
    'Security test approved service',
    1, 100.00, 0
);

UPDATE public.invoices
SET status = 'approved'
WHERE id = '40000000-0000-0000-0000-000000000006';


-- A void invoice must not be visible to the client.
INSERT INTO public.invoices (
    id, organization_id, direction, property_id,
    client_profile_id, billing_name, created_by
)
VALUES (
    '40000000-0000-0000-0000-000000000007',
    '10000000-0000-0000-0000-000000000001',
    'customer',
    '30000000-0000-0000-0000-000000000001',
    '20000000-0000-0000-0000-000000000002',
    'Security Test Void Client',
    '20000000-0000-0000-0000-000000000001'
);

INSERT INTO public.invoice_items (
    organization_id, invoice_id, description,
    quantity, unit_price, tax_rate
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000007',
    'Security test void service',
    1, 100.00, 0
);

UPDATE public.invoices
SET status = 'void',
    void_reason = 'Security test fixture'
WHERE id = '40000000-0000-0000-0000-000000000007';
-- An issued invoice in another organization must not be visible.
INSERT INTO public.invoices (
    id, organization_id, direction, property_id,
    client_profile_id, billing_name, created_by
)
VALUES (
    '40000000-0000-0000-0000-000000000003',
    '10000000-0000-0000-0000-000000000002',
    'customer',
    '30000000-0000-0000-0000-000000000002',
    NULL,
    'Security Test Client B',
    '20000000-0000-0000-0000-000000000004'
);

INSERT INTO public.invoice_items (
    organization_id,
    invoice_id,
    description,
    quantity,
    unit_price,
    tax_rate
)
VALUES (
    '10000000-0000-0000-0000-000000000002',
    '40000000-0000-0000-0000-000000000003',
    'Security test service',
    1,
    100.00,
    0
);

UPDATE public.invoices
SET status = 'sent'
WHERE id = '40000000-0000-0000-0000-000000000003';

-- ------------------------------------------------------------
-- 3. Create attachment metadata and its private Storage object.
-- ------------------------------------------------------------

INSERT INTO public.invoice_attachments (
    organization_id, invoice_id, file_name,
    storage_path, content_type, file_size, uploaded_by
)
VALUES (
    '10000000-0000-0000-0000-000000000001',
    '40000000-0000-0000-0000-000000000001',
    'security-test-invoice.pdf',
    '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/security-test-invoice.pdf',
    'application/pdf',
    1024,
    '20000000-0000-0000-0000-000000000001'
);

INSERT INTO storage.objects (bucket_id, name)
VALUES (
    'invoice-attachments',
    '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/security-test-invoice.pdf'
);

-- ------------------------------------------------------------
-- Attachment metadata must remain immutable, even for privileged database roles.
DO $$
DECLARE
    v_denied boolean := false;
BEGIN
    BEGIN
        UPDATE public.invoice_attachments
        SET file_name = 'tampered-security-test.pdf'
        WHERE invoice_id = '40000000-0000-0000-0000-000000000001';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'Attachment metadata cannot be changed. Remove the attachment and upload it again.' THEN
            RAISE;
        END IF;
        v_denied := true;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION
            'Attachment immutability test failed: privileged update was accepted.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.invoice_attachments
        WHERE invoice_id = '40000000-0000-0000-0000-000000000001'
          AND file_name = 'security-test-invoice.pdf'
    ) THEN
        RAISE EXCEPTION
            'Attachment immutability test failed: original metadata changed.';
    END IF;
END;
$$;
-- Temporary broad policy to verify that restrictive Storage guards
-- still enforce permissions when another permissive policy exists.
DROP POLICY IF EXISTS invoice_security_test_broad_storage_access ON storage.objects;

CREATE POLICY invoice_security_test_broad_storage_access
ON storage.objects
FOR ALL TO authenticated
USING (bucket_id = 'invoice-attachments')
WITH CHECK (bucket_id = 'invoice-attachments');
-- 4. Test administrator access under the authenticated role.
-- ------------------------------------------------------------

SET LOCAL ROLE authenticated;

SELECT set_config(
    'request.jwt.claim.sub',
    '20000000-0000-0000-0000-000000000001',
    true
);

SELECT set_config(
    'request.jwt.claims',
    '{"sub":"20000000-0000-0000-0000-000000000001","role":"authenticated"}',
    true
);

DO $$
DECLARE
    v_count integer;
    v_denied boolean;
BEGIN
    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE organization_id = '10000000-0000-0000-0000-000000000001';

    IF v_count <> 6 THEN
        RAISE EXCEPTION
            'Admin RLS test failed: expected 6 invoices in own organization, found %.',
            v_count;
    END IF;

    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE organization_id = '10000000-0000-0000-0000-000000000002';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Admin isolation test failed: Admin A can see % invoices in Organization B.',
            v_count;
    END IF;

    SELECT count(*) INTO v_count
    FROM public.invoice_attachments
    WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Admin attachment metadata test failed: expected 1 row, found %.',
            v_count;
    END IF;
    IF has_table_privilege(
        'authenticated',
        'public.invoice_attachments',
        'UPDATE'
    ) THEN
        RAISE EXCEPTION
            'Admin attachment security test failed: authenticated still has UPDATE privilege.';
    END IF;

    v_denied := false;

    BEGIN
        UPDATE public.invoice_attachments
        SET file_name = 'admin-tampered-security-test.pdf'
        WHERE invoice_id = '40000000-0000-0000-0000-000000000001';
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION
            'Admin attachment security test failed: Admin updated attachment metadata.';
    END IF;

    SELECT count(*) INTO v_count
    FROM storage.objects
    WHERE bucket_id = 'invoice-attachments'
      AND name =
        '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/security-test-invoice.pdf';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Admin Storage access test failed: expected 1 object, found %.',
            v_count;
    END IF;
    -- Admin can upload, update, and delete invoice Storage objects.
    INSERT INTO storage.objects (bucket_id, name)
    VALUES (
        'invoice-attachments',
        '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/admin-storage-write-test.pdf'
    );


    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN
        RAISE EXCEPTION 'Admin Storage upload test failed: expected 1 inserted object, found %.', v_count;
    END IF;

    -- Admin cannot upload an object with a malformed invoice Storage path.
    v_denied := false;

    BEGIN
        INSERT INTO storage.objects (bucket_id, name)
        VALUES ('invoice-attachments', 'invalid-invoice-storage-path.pdf');
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION
            'Admin Storage path test failed: malformed invoice path was accepted.';
    END IF;

    UPDATE storage.objects
    SET name = name
    WHERE bucket_id = 'invoice-attachments'
      AND name = '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/admin-storage-write-test.pdf';

    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count <> 1 THEN
        RAISE EXCEPTION 'Admin Storage update test failed: expected 1 updated object, found %.', v_count;
    END IF;

    -- Verify the Admin-only restrictive DELETE policy is installed.
    IF NOT EXISTS (
        SELECT 1
        FROM pg_policies
        WHERE schemaname = 'storage'
          AND tablename = 'objects'
          AND policyname = 'invoice_storage_invoice_bucket_delete_guard'
          AND cmd = 'DELETE'
          AND permissive = 'RESTRICTIVE'
          AND roles @> ARRAY['authenticated']::name[]
          AND qual ILIKE '%invoice_is_org_admin%'
    ) THEN
        RAISE EXCEPTION
            'Admin Storage DELETE policy test failed: restrictive Admin-only guard is missing or incorrect.';
    END IF;

    -- Recurring-run records are readable by admins, but writes
    -- must go through the SECURITY DEFINER generation function.
    IF NOT has_table_privilege(
        current_user,
        'public.recurring_invoice_runs',
        'SELECT'
    ) THEN
        RAISE EXCEPTION
            'Recurring-run security test failed: authenticated admin lacks SELECT.';
    END IF;

    IF has_table_privilege(
        current_user,
        'public.recurring_invoice_runs',
        'INSERT'
    ) THEN
        RAISE EXCEPTION
            'Recurring-run security test failed: direct INSERT is still granted.';
    END IF;

    IF has_table_privilege(
        current_user,
        'public.recurring_invoice_runs',
        'UPDATE'
    ) THEN
        RAISE EXCEPTION
            'Recurring-run security test failed: direct UPDATE is still granted.';
    END IF;

    IF NOT has_function_privilege(
        current_user,
        'public.generate_recurring_invoice_draft(uuid,date)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION
            'Recurring-run security test failed: generation function EXECUTE is missing.';
    END IF;
END;
$$;

RESET ROLE;

-- ------------------------------------------------------------
-- 5. Test assigned client read access and write restrictions.
-- ------------------------------------------------------------

SET LOCAL ROLE authenticated;

SELECT set_config(
    'request.jwt.claim.sub',
    '20000000-0000-0000-0000-000000000002',
    true
);

SELECT set_config(
    'request.jwt.claims',
    '{"sub":"20000000-0000-0000-0000-000000000002","role":"authenticated"}',
    true
);

DO $$
DECLARE
    v_count integer;
    v_rows integer;
    v_denied boolean;
BEGIN
    -- Client can see their issued invoice.
    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE id = '40000000-0000-0000-0000-000000000001';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Client invoice read test failed: expected issued invoice to be visible.';
    END IF;
    -- Client cannot see a vendor invoice in their own organization.
    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE id = '40000000-0000-0000-0000-000000000005';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client vendor invoice isolation test failed: vendor invoice is visible.';
    END IF;

    -- Client cannot see vendor invoice line items.
    SELECT count(*) INTO v_count
    FROM public.invoice_items
    WHERE invoice_id = '40000000-0000-0000-0000-000000000005';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client vendor invoice item isolation test failed: found % rows.',
            v_count;
    END IF;

    -- Client cannot see vendor invoice attachment metadata.
    SELECT count(*) INTO v_count
    FROM public.invoice_attachments
    WHERE invoice_id = '40000000-0000-0000-0000-000000000005';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client vendor attachment isolation test failed: found % rows.',
            v_count;
    END IF;

    -- Client cannot see the vendor invoice Storage object.
    SELECT count(*) INTO v_count
    FROM storage.objects
    WHERE bucket_id = 'invoice-attachments'
      AND name =
        '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000005/security-test-vendor-invoice.pdf';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client vendor Storage isolation test failed: vendor object is visible.';
    END IF;
    -- Client cannot see an approved invoice.
    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE id = '40000000-0000-0000-0000-000000000006';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client approved invoice isolation test failed: approved invoice is visible.';
    END IF;

    -- Client cannot see a void invoice.
    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE id = '40000000-0000-0000-0000-000000000007';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client void invoice isolation test failed: void invoice is visible.';
    END IF;
    -- Client cannot see their draft invoice.
    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE id = '40000000-0000-0000-0000-000000000002';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client draft isolation test failed: draft invoice is visible.';
    END IF;

    -- Client cannot see another organization's invoice.
    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE id = '40000000-0000-0000-0000-000000000003';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client organization isolation test failed.';
    END IF;

    -- Client can read line items for visible invoices.
    SELECT count(*) INTO v_count
    FROM public.invoice_items
    WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Client invoice item test failed: expected 1 row, found %.',
            v_count;
    END IF;

    -- Client can read payment history.
    SELECT count(*) INTO v_count
    FROM public.invoice_payments
    WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Client payment history test failed: expected 1 row, found %.',
            v_count;
    END IF;

    -- Client can read credit applications for the visible invoice.
    SELECT count(*) INTO v_count
    FROM public.invoice_credit_applications
    WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Client credit application test failed: expected 1 row, found %.',
            v_count;
    END IF;

    -- Client cannot insert a payment.
    v_denied := false;

    BEGIN
        INSERT INTO public.invoice_payments (
            organization_id, invoice_id, payment_type,
            amount, payment_method
        )
        VALUES (
            '10000000-0000-0000-0000-000000000001',
            '40000000-0000-0000-0000-000000000001',
            'received', 1.00, 'unauthorized test'
        );
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION
            'Client payment security test failed: client inserted a payment.';
    END IF;

    -- Client cannot void or otherwise update an existing payment.
    v_denied := false;
    v_rows := 0;

    BEGIN
        UPDATE public.invoice_payments
        SET status = 'void',
            void_reason = 'Unauthorized client void attempt'
        WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

        GET DIAGNOSTICS v_rows = ROW_COUNT;
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied AND v_rows <> 0 THEN
        RAISE EXCEPTION
            'Client payment security test failed: client updated a payment.';
    END IF;

    -- Client cannot delete a payment.
    v_denied := false;
    v_rows := 0;

    BEGIN
        DELETE FROM public.invoice_payments
        WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

        GET DIAGNOSTICS v_rows = ROW_COUNT;
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied AND v_rows <> 0 THEN
        RAISE EXCEPTION
            'Client payment security test failed: client deleted a payment.';
    END IF;

    -- Client cannot insert a credit application.
    v_denied := false;

    BEGIN
        INSERT INTO public.invoice_credit_applications (
            organization_id, credit_note_id, invoice_id, amount
        )
        VALUES (
            '10000000-0000-0000-0000-000000000001',
            '40000000-0000-0000-0000-000000000004',
            '40000000-0000-0000-0000-000000000001',
            1.00
        );
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION
            'Client credit security test failed: client inserted a credit application.';
    END IF;

    -- Client cannot void or otherwise update an existing credit application.
    v_denied := false;
    v_rows := 0;

    BEGIN
        UPDATE public.invoice_credit_applications
        SET status = 'void',
            void_reason = 'Unauthorized client void attempt'
        WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

        GET DIAGNOSTICS v_rows = ROW_COUNT;
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied AND v_rows <> 0 THEN
        RAISE EXCEPTION
            'Client credit security test failed: client updated a credit application.';
    END IF;

    -- Client cannot delete a credit application.
    v_denied := false;
    v_rows := 0;

    BEGIN
        DELETE FROM public.invoice_credit_applications
        WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

        GET DIAGNOSTICS v_rows = ROW_COUNT;
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied AND v_rows <> 0 THEN
        RAISE EXCEPTION
            'Client credit security test failed: client deleted a credit application.';
    END IF;
    -- Client can read attachment metadata for the visible invoice.
    SELECT count(*) INTO v_count
    FROM public.invoice_attachments
    WHERE invoice_id = '40000000-0000-0000-0000-000000000001';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Client attachment metadata test failed: expected 1 row, found %.',
            v_count;
    END IF;

    -- Client can read the matching private Storage object.
    SELECT count(*) INTO v_count
    FROM storage.objects
    WHERE bucket_id = 'invoice-attachments'
      AND name =
        '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/security-test-invoice.pdf';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Client Storage read test failed: expected 1 object, found %.',
            v_count;
    END IF;

    -- Client cannot read invoice activity.
    SELECT count(*) INTO v_count
    FROM public.invoice_activity
    WHERE organization_id = '10000000-0000-0000-0000-000000000001';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Client activity isolation test failed: found % rows.',
            v_count;
    END IF;

    -- Client cannot insert invoices.
    v_denied := false;

    BEGIN
        INSERT INTO public.invoices (
            organization_id, direction, property_id,
            client_profile_id, billing_name
        )
        VALUES (
            '10000000-0000-0000-0000-000000000001',
            'customer',
            '30000000-0000-0000-0000-000000000001',
            '20000000-0000-0000-0000-000000000002',
            'Unauthorized Client Invoice'
        );
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION
            'Client write test failed: client was able to insert an invoice.';
    END IF;

    -- Client cannot update an existing invoice.
    UPDATE public.invoices
    SET notes = 'Unauthorized client update'
    WHERE id = '40000000-0000-0000-0000-000000000001';

    GET DIAGNOSTICS v_rows = ROW_COUNT;

    IF v_rows <> 0 THEN
        RAISE EXCEPTION
            'Client write test failed: client updated an invoice.';
    END IF;

    -- Client cannot insert attachment metadata.
    v_denied := false;

    BEGIN
        INSERT INTO public.invoice_attachments (
            organization_id, invoice_id, file_name, storage_path
        )
        VALUES (
            '10000000-0000-0000-0000-000000000001',
            '40000000-0000-0000-0000-000000000001',
            'unauthorized.pdf',
            '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/unauthorized.pdf'
        );
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION
            'Client write test failed: client inserted attachment metadata.';
    END IF;

    -- Client cannot upload an object to the private invoice bucket.
    v_denied := false;

    BEGIN
        INSERT INTO storage.objects (bucket_id, name)
        VALUES (
            'invoice-attachments',
            '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/unauthorized-upload.pdf'
        );
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied THEN
        RAISE EXCEPTION
            'Client Storage write test failed: client inserted an object.';
    END IF;

    -- Client cannot update an invoice Storage object, even under a broad policy.
    v_denied := false;
    v_rows := 0;

    BEGIN
        UPDATE storage.objects
        SET name = name
        WHERE bucket_id = 'invoice-attachments'
          AND name =
            '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/security-test-invoice.pdf';

        GET DIAGNOSTICS v_rows = ROW_COUNT;
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied AND v_rows <> 0 THEN
        RAISE EXCEPTION
            'Client Storage security test failed: client updated an invoice object.';
    END IF;

    -- Client cannot delete an invoice Storage object, even under a broad policy.
    v_denied := false;
    v_rows := 0;

    BEGIN
        DELETE FROM storage.objects
        WHERE bucket_id = 'invoice-attachments'
          AND name =
            '10000000-0000-0000-0000-000000000001/40000000-0000-0000-0000-000000000001/security-test-invoice.pdf';

        GET DIAGNOSTICS v_rows = ROW_COUNT;
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied AND v_rows <> 0 THEN
        RAISE EXCEPTION
            'Client Storage security test failed: client deleted an invoice object.';
    END IF;
END;
$$;

RESET ROLE;

-- ------------------------------------------------------------
-- 6. Test that an unassigned client cannot see the invoice.
-- ------------------------------------------------------------

SET LOCAL ROLE authenticated;

SELECT set_config(
    'request.jwt.claim.sub',
    '20000000-0000-0000-0000-000000000003',
    true
);

SELECT set_config(
    'request.jwt.claims',
    '{"sub":"20000000-0000-0000-0000-000000000003","role":"authenticated"}',
    true
);

DO $$
DECLARE
    v_count integer;
BEGIN
    SELECT count(*) INTO v_count
    FROM public.invoices
    WHERE id = '40000000-0000-0000-0000-000000000001';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Unassigned client test failed: unassigned client can see the invoice.';
    END IF;

    SELECT count(*) INTO v_count
    FROM storage.objects
    WHERE bucket_id = 'invoice-attachments';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Unassigned client Storage test failed: found % objects.',
            v_count;
    END IF;
END;
$$;

RESET ROLE;

-- ------------------------------------------------------------
-- 7. Test anonymous access to invoice data and private Storage.
-- ------------------------------------------------------------

SET LOCAL ROLE anon;

SELECT set_config(
    'request.jwt.claim.sub',
    '',
    true
);

SELECT set_config(
    'request.jwt.claims',
    '{"role":"anon"}',
    true
);

DO $$
DECLARE
    v_count integer;
    v_denied boolean;
BEGIN
    -- Anonymous users must not read invoice records.
    v_denied := false;

    BEGIN
        SELECT count(*) INTO v_count
        FROM public.invoices;
    EXCEPTION WHEN insufficient_privilege THEN
        v_denied := true;
    END;

    IF NOT v_denied AND v_count <> 0 THEN
        RAISE EXCEPTION
            'Anonymous invoice access test failed: anon can see % invoices.',
            v_count;
    END IF;

    -- Anonymous users must not read objects in the private invoice bucket.
    SELECT count(*) INTO v_count
    FROM storage.objects
    WHERE bucket_id = 'invoice-attachments';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Anonymous Storage test failed: anon can see % invoice objects.',
            v_count;
    END IF;
END;
$$;

RESET ROLE;

ROLLBACK;

SELECT 'PASS: invoice RLS and private Storage security tests completed.' AS result;
