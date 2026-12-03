
-- PropertyCare Pal
-- Runtime Test 1: Invoice numbering and creation activity
-- Runs entirely inside a transaction and rolls back all test data.

BEGIN;

DO $$
DECLARE
    v_org_a uuid;
    v_org_b uuid;
    v_property_a uuid;
    v_property_b uuid;

    v_customer_1 text;
    v_customer_2 text;
    v_vendor_1 text;
    v_customer_org_b text;

    v_activity_count integer;
BEGIN
    -- Create two isolated test organizations.
    INSERT INTO public.organizations (name)
    VALUES ('Invoice Runtime Test Organization A')
    RETURNING id INTO v_org_a;

    INSERT INTO public.organizations (name)
    VALUES ('Invoice Runtime Test Organization B')
    RETURNING id INTO v_org_b;

    -- Create one property for each organization.
    INSERT INTO public.properties (
        organization_id,
        name
    )
    VALUES (v_org_a, 'Runtime Test Property A')
    RETURNING id INTO v_property_a;

    INSERT INTO public.properties (
        organization_id,
        name
    )
    VALUES (v_org_b, 'Runtime Test Property B')
    RETURNING id INTO v_property_b;

    -- First customer invoice in Organization A.
    INSERT INTO public.invoices (
        organization_id,
        direction,
        property_id,
        billing_name,
        created_by
    )
    VALUES (
        v_org_a,
        'customer',
        v_property_a,
        'Test Customer A',
        NULL
    )
    RETURNING invoice_number INTO v_customer_1;

    -- Second customer invoice in Organization A.
    INSERT INTO public.invoices (
        organization_id,
        direction,
        property_id,
        billing_name,
        created_by
    )
    VALUES (
        v_org_a,
        'customer',
        v_property_a,
        'Test Customer A',
        NULL
    )
    RETURNING invoice_number INTO v_customer_2;

    -- First vendor invoice in Organization A.
    INSERT INTO public.invoices (
        organization_id,
        direction,
        vendor_name,
        created_by
    )
    VALUES (
        v_org_a,
        'vendor',
        'Test Vendor A',
        NULL
    )
    RETURNING invoice_number INTO v_vendor_1;

    -- First customer invoice in Organization B.
    INSERT INTO public.invoices (
        organization_id,
        direction,
        property_id,
        billing_name,
        created_by
    )
    VALUES (
        v_org_b,
        'customer',
        v_property_b,
        'Test Customer B',
        NULL
    )
    RETURNING invoice_number INTO v_customer_org_b;

    -- Verify automatic numbering.
    IF v_customer_1 <> 'INV-00001' THEN
        RAISE EXCEPTION
            'Organization A first customer number incorrect: %',
            v_customer_1;
    END IF;

    IF v_customer_2 <> 'INV-00002' THEN
        RAISE EXCEPTION
            'Organization A second customer number incorrect: %',
            v_customer_2;
    END IF;

    IF v_vendor_1 <> 'VEN-00001' THEN
        RAISE EXCEPTION
            'Organization A first vendor number incorrect: %',
            v_vendor_1;
    END IF;

    IF v_customer_org_b <> 'INV-00001' THEN
        RAISE EXCEPTION
            'Organization B customer numbering is not independent: %',
            v_customer_org_b;
    END IF;

    -- Verify that all four invoice creation events were recorded.
    SELECT count(*)
    INTO v_activity_count
    FROM public.invoice_activity
    WHERE organization_id IN (v_org_a, v_org_b)
      AND activity_type = 'created'
      AND description = 'Invoice draft created.';

    IF v_activity_count <> 4 THEN
        RAISE EXCEPTION
            'Expected 4 invoice creation activity records; found %',
            v_activity_count;
    END IF;

    RAISE NOTICE 'PASS: Organization A customer numbering: %, %',
        v_customer_1, v_customer_2;

    RAISE NOTICE 'PASS: Organization A vendor numbering: %',
        v_vendor_1;

    RAISE NOTICE 'PASS: Organization B independent numbering: %',
        v_customer_org_b;

    RAISE NOTICE 'PASS: All four invoice creation activity records exist.';
END;
$$;

-- Remove all test organizations, properties, invoices,
-- activity records, and counter changes.
ROLLBACK;

-- Successful completion reaches this statement.
SELECT 'PASS: Invoice runtime test completed and rolled back.' AS result;
