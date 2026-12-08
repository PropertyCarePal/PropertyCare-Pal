
-- PropertyCare Pal
-- Runtime Test 6: Invoice status transitions and lifecycle rules
-- All test data is rolled back at the end.

BEGIN;

DO $$
DECLARE
    v_org_id uuid;
    v_property_id uuid;

    v_invoice_id uuid;
    v_empty_invoice_id uuid;
    v_void_invoice_id uuid;

    v_rejected boolean;
    v_status text;
    v_total numeric(12,2);
    v_approved_at timestamptz;
    v_sent_at timestamptz;
    v_voided_at timestamptz;
BEGIN
    -- --------------------------------------------------------
    -- 1. Create organization and property.
    -- --------------------------------------------------------

    INSERT INTO public.organizations (name)
    VALUES ('Invoice Lifecycle Test Organization')
    RETURNING id INTO v_org_id;

    INSERT INTO public.properties (organization_id, name)
    VALUES (v_org_id, 'Lifecycle Test Property')
    RETURNING id INTO v_property_id;

    -- --------------------------------------------------------
    -- 2. Create a draft invoice with a valid line item.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id,
        direction,
        property_id,
        billing_name,
        due_date,
        created_by
    )
    VALUES (
        v_org_id,
        'customer',
        v_property_id,
        'Lifecycle Test Customer',
        CURRENT_DATE + 30,
        NULL
    )
    RETURNING id INTO v_invoice_id;

    IF NOT EXISTS (
        SELECT 1
        FROM public.invoices
        WHERE id = v_invoice_id
          AND status = 'draft'
    ) THEN
        RAISE EXCEPTION 'A new invoice was not created as a draft.';
    END IF;

    INSERT INTO public.invoice_items (
        organization_id,
        invoice_id,
        description,
        quantity,
        unit_price,
        tax_rate
    )
    VALUES (
        v_org_id,
        v_invoice_id,
        'Lifecycle test service',
        1,
        100.00,
        0
    );

    -- --------------------------------------------------------
    -- 3. Reject approval when an invoice has no line items.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id,
        direction,
        property_id,
        billing_name,
        created_by
    )
    VALUES (
        v_org_id,
        'customer',
        v_property_id,
        'Empty Invoice Customer',
        NULL
    )
    RETURNING id INTO v_empty_invoice_id;

    v_rejected := false;

    BEGIN
        UPDATE public.invoices
        SET status = 'approved'
        WHERE id = v_empty_invoice_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'An invoice without line items was incorrectly approved.';
    END IF;

    -- --------------------------------------------------------
    -- 4. Reject an invalid draft-to-paid transition.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        UPDATE public.invoices
        SET status = 'paid'
        WHERE id = v_invoice_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'A draft invoice incorrectly transitioned directly to paid.';
    END IF;

    -- --------------------------------------------------------
    -- 5. Approve the invoice and verify approval timestamp.
    -- --------------------------------------------------------

    UPDATE public.invoices
    SET status = 'approved'
    WHERE id = v_invoice_id
      AND organization_id = v_org_id;

    SELECT approved_at
    INTO v_approved_at
    FROM public.invoices
    WHERE id = v_invoice_id;

    IF v_approved_at IS NULL THEN
        RAISE EXCEPTION
            'Approval did not populate approved_at.';
    END IF;

    -- --------------------------------------------------------
    -- 6. Send the approved invoice and verify timestamp.
    -- --------------------------------------------------------

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_invoice_id
      AND organization_id = v_org_id;

    SELECT status, sent_at, total_amount
    INTO v_status, v_sent_at, v_total
    FROM public.invoices
    WHERE id = v_invoice_id;

    IF v_status <> 'sent' OR v_sent_at IS NULL THEN
        RAISE EXCEPTION
            'Approved invoice did not transition to sent correctly.';
    END IF;

    IF v_total <> 100.00 THEN
        RAISE EXCEPTION
            'Invoice total was not calculated correctly. Expected 100.00, got %.',
            v_total;
    END IF;

    -- --------------------------------------------------------
    -- 7. Reject changes to issued invoice financial details.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        UPDATE public.invoices
        SET total_amount = 125.00
        WHERE id = v_invoice_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'Issued invoice financial details were incorrectly editable.';
    END IF;

    -- --------------------------------------------------------
    -- 8. Reject overdue status when due date is in the future.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        UPDATE public.invoices
        SET status = 'overdue'
        WHERE id = v_invoice_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'An invoice with a future due date was incorrectly marked overdue.';
    END IF;

    -- --------------------------------------------------------
    -- 9. Record a partial payment and verify automatic status.
    -- --------------------------------------------------------

    INSERT INTO public.invoice_payments (
        organization_id,
        invoice_id,
        payment_type,
        amount,
        payment_method,
        recorded_by
    )
    VALUES (
        v_org_id,
        v_invoice_id,
        'received',
        40.00,
        'test',
        NULL
    );

    SELECT status
    INTO v_status
    FROM public.invoices
    WHERE id = v_invoice_id;

    IF v_status <> 'partially_paid' THEN
        RAISE EXCEPTION
            'A partial payment did not automatically set partially_paid. Actual status: %.',
            v_status;
    END IF;

    -- --------------------------------------------------------
    -- 10. Record the remaining payment and verify paid status.
    -- --------------------------------------------------------

    INSERT INTO public.invoice_payments (
        organization_id,
        invoice_id,
        payment_type,
        amount,
        payment_method,
        recorded_by
    )
    VALUES (
        v_org_id,
        v_invoice_id,
        'received',
        60.00,
        'test',
        NULL
    );

    SELECT status
    INTO v_status
    FROM public.invoices
    WHERE id = v_invoice_id;

    IF v_status <> 'paid' THEN
        RAISE EXCEPTION
            'Full payment did not automatically set paid. Actual status: %.',
            v_status;
    END IF;

    -- --------------------------------------------------------
    -- 11. Reject voiding an invoice with active recorded payments.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        UPDATE public.invoices
        SET status = 'void',
            void_reason = 'Lifecycle test void attempt'
        WHERE id = v_invoice_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'An invoice with active recorded payments was incorrectly voided.';
    END IF;

    -- --------------------------------------------------------
    -- 12. Reject voiding without a reason.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        UPDATE public.invoices
        SET status = 'void',
            void_reason = NULL
        WHERE id = v_empty_invoice_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'An invoice was incorrectly voided without a reason.';
    END IF;

    -- --------------------------------------------------------
    -- 13. Successfully void a draft invoice with a reason.
    -- --------------------------------------------------------

    UPDATE public.invoices
    SET status = 'void',
        void_reason = 'Created in error'
    WHERE id = v_empty_invoice_id
      AND organization_id = v_org_id;

    SELECT status, voided_at
    INTO v_status, v_voided_at
    FROM public.invoices
    WHERE id = v_empty_invoice_id;

    IF v_status <> 'void' OR v_voided_at IS NULL THEN
        RAISE EXCEPTION
            'A valid draft void operation did not complete correctly.';
    END IF;

    -- --------------------------------------------------------
    -- 14. Reject modifications to a voided invoice.
    -- --------------------------------------------------------

    v_rejected := false;

    BEGIN
        UPDATE public.invoices
        SET notes = 'Attempted modification after voiding'
        WHERE id = v_empty_invoice_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
    END;

    IF NOT v_rejected THEN
        RAISE EXCEPTION
            'A voided invoice was incorrectly modified.';
    END IF;

    RAISE NOTICE
        'Runtime Test 6 passed: invoice lifecycle and status transitions verified.';
END;
$$;

ROLLBACK;

SELECT 'Runtime Test 6 passed' AS result;
