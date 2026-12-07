
-- PropertyCare Pal
-- Runtime Test 5: Invoice relationships and organization isolation
-- All test data is rolled back at the end.

BEGIN;

DO $$
DECLARE
    v_org_a uuid;
    v_org_b uuid;

    v_property_a uuid;
    v_property_b uuid;

    v_vendor_a uuid;
    v_vendor_b uuid;

    v_work_order_a uuid;
    v_work_order_b uuid;

    v_invoice_a uuid;
    v_invoice_b uuid;
    v_vendor_invoice_a uuid;

    v_credit_note_a uuid;
    v_credit_note_b uuid;

    v_rejected boolean;
BEGIN
    -- --------------------------------------------------------
    -- 1. Create two isolated organizations and their records.
    -- --------------------------------------------------------

    INSERT INTO public.organizations (name)
    VALUES ('Invoice Relationship Test Organization A')
    RETURNING id INTO v_org_a;

    INSERT INTO public.organizations (name)
    VALUES ('Invoice Relationship Test Organization B')
    RETURNING id INTO v_org_b;

    INSERT INTO public.properties (organization_id, name)
    VALUES (v_org_a, 'Relationship Test Property A')
    RETURNING id INTO v_property_a;

    INSERT INTO public.properties (organization_id, name)
    VALUES (v_org_b, 'Relationship Test Property B')
    RETURNING id INTO v_property_b;

    INSERT INTO public.vendors (organization_id, company_name)
    VALUES (v_org_a, 'Relationship Test Vendor A')
    RETURNING id INTO v_vendor_a;

    INSERT INTO public.vendors (organization_id, company_name)
    VALUES (v_org_b, 'Relationship Test Vendor B')
    RETURNING id INTO v_vendor_b;

    INSERT INTO public.work_orders (
        organization_id, property_id, title, status
    )
    VALUES (
        v_org_a, v_property_a, 'Relationship Test Work Order A', 'Completed'
    )
    RETURNING id INTO v_work_order_a;

    INSERT INTO public.work_orders (
        organization_id, property_id, title, status
    )
    VALUES (
        v_org_b, v_property_b, 'Relationship Test Work Order B', 'Completed'
    )
    RETURNING id INTO v_work_order_b;

    -- --------------------------------------------------------
    -- 2. Create valid customer invoices in both organizations.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id,
        direction,
        property_id,
        work_order_id,
        billing_name,
        created_by
    )
    VALUES (
        v_org_a,
        'customer',
        v_property_a,
        v_work_order_a,
        'Relationship Customer A',
        NULL
    )
    RETURNING id INTO v_invoice_a;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description,
        quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_a, v_invoice_a, 'Organization A service',
        1, 100.00, 0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_invoice_a
      AND organization_id = v_org_a;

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
        'Relationship Customer B',
        NULL
    )
    RETURNING id INTO v_invoice_b;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description,
        quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_b, v_invoice_b, 'Organization B service',
        1, 100.00, 0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_invoice_b
      AND organization_id = v_org_b;

    -- --------------------------------------------------------
    -- 3. Confirm a valid vendor invoice relationship works.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id,
        direction,
        vendor_id,
        vendor_name,
        created_by
    )
    VALUES (
        v_org_a,
        'vendor',
        v_vendor_a,
        'Relationship Test Vendor A',
        NULL
    )
    RETURNING id INTO v_vendor_invoice_a;

    -- --------------------------------------------------------
    -- 4. Reject a property belonging to another organization.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        INSERT INTO public.invoices (
            organization_id, direction, property_id,
            billing_name, created_by
        )
        VALUES (
            v_org_a, 'customer', v_property_b,
            'Invalid Cross Organization Property', NULL
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'FAILED: Invoice accepted a property from another organization.';
    END IF;

    -- --------------------------------------------------------
    -- 5. Reject a work order belonging to another organization.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        INSERT INTO public.invoices (
            organization_id, direction, property_id,
            work_order_id, billing_name, created_by
        )
        VALUES (
            v_org_a, 'customer', v_property_a,
            v_work_order_b, 'Invalid Cross Organization Work Order', NULL
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'FAILED: Invoice accepted a work order from another organization.';
    END IF;

    -- --------------------------------------------------------
    -- 6. Reject a vendor belonging to another organization.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        INSERT INTO public.invoices (
            organization_id, direction, vendor_id,
            vendor_name, created_by
        )
        VALUES (
            v_org_a, 'vendor', v_vendor_b,
            'Invalid Cross Organization Vendor', NULL
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'FAILED: Invoice accepted a vendor from another organization.';
    END IF;

    -- --------------------------------------------------------
    -- 7. Reject a credit note referencing another organization's
    --    original invoice.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        INSERT INTO public.invoices (
            organization_id,
            direction,
            document_type,
            property_id,
            billing_name,
            related_invoice_id,
            created_by
        )
        VALUES (
            v_org_a,
            'customer',
            'credit_note',
            v_property_a,
            'Invalid Cross Organization Credit Note',
            v_invoice_b,
            NULL
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'FAILED: Credit note accepted another organization invoice.';
    END IF;

    -- --------------------------------------------------------
    -- 8. Reject a line item attached across organizations.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        INSERT INTO public.invoice_items (
            organization_id, invoice_id, description,
            quantity, unit_price, tax_rate
        )
        VALUES (
            v_org_a, v_invoice_b, 'Invalid Cross Organization Item',
            1, 10.00, 0
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'FAILED: Line item was attached to another organization invoice.';
    END IF;

    -- --------------------------------------------------------
    -- 9. Reject a payment attached across organizations.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        INSERT INTO public.invoice_payments (
            organization_id, invoice_id, payment_type,
            amount, recorded_by
        )
        VALUES (
            v_org_a, v_invoice_b, 'received',
            10.00, NULL
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'FAILED: Payment was attached to another organization invoice.';
    END IF;

    -- --------------------------------------------------------
    -- 10. Create valid credit notes in both organizations.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id,
        direction,
        document_type,
        property_id,
        billing_name,
        related_invoice_id,
        created_by
    )
    VALUES (
        v_org_a,
        'customer',
        'credit_note',
        v_property_a,
        'Relationship Customer A',
        v_invoice_a,
        NULL
    )
    RETURNING id INTO v_credit_note_a;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description,
        quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_a, v_credit_note_a, 'Organization A credit',
        1, 10.00, 0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_credit_note_a
      AND organization_id = v_org_a;

    INSERT INTO public.invoices (
        organization_id,
        direction,
        document_type,
        property_id,
        billing_name,
        related_invoice_id,
        created_by
    )
    VALUES (
        v_org_b,
        'customer',
        'credit_note',
        v_property_b,
        'Relationship Customer B',
        v_invoice_b,
        NULL
    )
    RETURNING id INTO v_credit_note_b;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description,
        quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_b, v_credit_note_b, 'Organization B credit',
        1, 10.00, 0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_credit_note_b
      AND organization_id = v_org_b;

    -- --------------------------------------------------------
    -- 11. Reject a credit application with a foreign credit note.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        INSERT INTO public.invoice_credit_applications (
            organization_id, credit_note_id, invoice_id, amount
        )
        VALUES (
            v_org_a, v_credit_note_b, v_invoice_a, 1.00
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'FAILED: Credit application accepted a foreign credit note.';
    END IF;

    -- --------------------------------------------------------
    -- 12. Reject a credit application with a foreign invoice.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        INSERT INTO public.invoice_credit_applications (
            organization_id, credit_note_id, invoice_id, amount
        )
        VALUES (
            v_org_a, v_credit_note_a, v_invoice_b, 1.00
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'FAILED: Credit application accepted a foreign invoice.';
    END IF;

    -- --------------------------------------------------------
    -- 13. Confirm valid same-organization payment and credit
    --     application relationships work.
    -- --------------------------------------------------------

    INSERT INTO public.invoice_payments (
        organization_id, invoice_id, payment_type,
        amount, recorded_by
    )
    VALUES (
        v_org_a, v_invoice_a, 'received',
        10.00, NULL
    );

    INSERT INTO public.invoice_credit_applications (
        organization_id, credit_note_id, invoice_id, amount
    )
    VALUES (
        v_org_a, v_credit_note_a, v_invoice_a, 5.00
    );

    RAISE NOTICE
        'Runtime Test 5 passed: organization relationships and isolation verified.';
END;
$$;

ROLLBACK;

SELECT 'Runtime Test 5 passed' AS result;
