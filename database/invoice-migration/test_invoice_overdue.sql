


-- PropertyCare Pal
-- Runtime Test 10: Overdue invoice refresh and past-due balances
-- All test data is rolled back at the end.

BEGIN;

DO $$
DECLARE
    v_org_id uuid;
    v_property_id uuid;

    v_unpaid_invoice_id uuid;
    v_partial_invoice_id uuid;
    v_credit_invoice_id uuid;
    v_credit_note_id uuid;
    v_future_invoice_id uuid;

    v_updated_count integer;
    v_status text;
    v_balance numeric(12,2);
    v_amount_paid numeric(12,2);
    v_amount_credited numeric(12,2);
    v_is_past_due boolean;
BEGIN
    -- Create temporary organization and property.
    INSERT INTO public.organizations (name)
    VALUES ('Invoice Overdue Runtime Test')
    RETURNING id INTO v_org_id;

    INSERT INTO public.properties (organization_id, name)
    VALUES (v_org_id, 'Overdue Test Property')
    RETURNING id INTO v_property_id;

    -- --------------------------------------------------------
    -- 1. Create a fully unpaid invoice that becomes past due.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id, direction, property_id, billing_name, created_by
    )
    VALUES (
        v_org_id, 'customer', v_property_id, 'Overdue Test Customer', NULL
    )
    RETURNING id INTO v_unpaid_invoice_id;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description, quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_unpaid_invoice_id, 'Unpaid test service', 1, 200.00, 0
    );

    UPDATE public.invoices
    SET due_date = CURRENT_DATE + 30
    WHERE id = v_unpaid_invoice_id
      AND organization_id = v_org_id;

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_unpaid_invoice_id
      AND organization_id = v_org_id;

    ALTER TABLE public.invoices
    DISABLE TRIGGER invoices_protect_identity;

    UPDATE public.invoices
    SET due_date = CURRENT_DATE - 1
    WHERE id = v_unpaid_invoice_id
      AND organization_id = v_org_id;

    ALTER TABLE public.invoices
    ENABLE TRIGGER invoices_protect_identity;

    -- --------------------------------------------------------
    -- 2. Create a past-due invoice with a partial payment.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id, direction, property_id, billing_name, created_by
    )
    VALUES (
        v_org_id, 'customer', v_property_id, 'Overdue Test Customer', NULL
    )
    RETURNING id INTO v_partial_invoice_id;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description, quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_partial_invoice_id, 'Partial test service', 2, 100.00, 0
    );

    UPDATE public.invoices
    SET due_date = CURRENT_DATE + 30
    WHERE id = v_partial_invoice_id
      AND organization_id = v_org_id;

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_partial_invoice_id
      AND organization_id = v_org_id;

    ALTER TABLE public.invoices
    DISABLE TRIGGER invoices_protect_identity;

    UPDATE public.invoices
    SET due_date = CURRENT_DATE - 1
    WHERE id = v_partial_invoice_id
      AND organization_id = v_org_id;

    ALTER TABLE public.invoices
    ENABLE TRIGGER invoices_protect_identity;

    INSERT INTO public.invoice_payments (
        organization_id, invoice_id, payment_type, amount, payment_method, recorded_by
    )
    VALUES (
        v_org_id, v_partial_invoice_id, 'received', 75.00, 'test', NULL
    );

    -- --------------------------------------------------------
    -- 3. Create a past-due invoice with an applied credit.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id, direction, property_id, billing_name, created_by
    )
    VALUES (
        v_org_id, 'customer', v_property_id, 'Overdue Test Customer', NULL
    )
    RETURNING id INTO v_credit_invoice_id;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description, quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_credit_invoice_id, 'Credit test service', 2, 100.00, 0
    );

    UPDATE public.invoices
    SET due_date = CURRENT_DATE + 30
    WHERE id = v_credit_invoice_id
      AND organization_id = v_org_id;

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_credit_invoice_id
      AND organization_id = v_org_id;

    ALTER TABLE public.invoices
    DISABLE TRIGGER invoices_protect_identity;

    UPDATE public.invoices
    SET due_date = CURRENT_DATE - 1
    WHERE id = v_credit_invoice_id
      AND organization_id = v_org_id;

    ALTER TABLE public.invoices
    ENABLE TRIGGER invoices_protect_identity;

    -- Create and issue a $100 credit note linked to this invoice.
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
        v_org_id,
        'customer',
        'credit_note',
        v_property_id,
        'Overdue Test Customer',
        v_credit_invoice_id,
        NULL
    )
    RETURNING id INTO v_credit_note_id;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description, quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_credit_note_id, 'Credit adjustment', 1, 100.00, 0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_credit_note_id
      AND organization_id = v_org_id;

    INSERT INTO public.invoice_credit_applications (
        organization_id, credit_note_id, invoice_id, amount
    )
    VALUES (
        v_org_id, v_credit_note_id, v_credit_invoice_id, 40.00
    );

    -- --------------------------------------------------------
    -- 4. Create a fully unpaid invoice that is not yet due.
    -- --------------------------------------------------------

    INSERT INTO public.invoices (
        organization_id, direction, property_id, billing_name, created_by
    )
    VALUES (
        v_org_id, 'customer', v_property_id, 'Overdue Test Customer', NULL
    )
    RETURNING id INTO v_future_invoice_id;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description, quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_future_invoice_id, 'Future test service', 1, 200.00, 0
    );

    UPDATE public.invoices
    SET due_date = CURRENT_DATE + 30
    WHERE id = v_future_invoice_id
      AND organization_id = v_org_id;

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_future_invoice_id
      AND organization_id = v_org_id;

    -- --------------------------------------------------------
    -- 5. Verify the partially paid invoice before refresh.
    -- --------------------------------------------------------

    SELECT i.status, b.balance_due, b.amount_paid, b.is_past_due
    INTO v_status, v_balance, v_amount_paid, v_is_past_due
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_partial_invoice_id;

    IF v_status <> 'partially_paid'
       OR v_balance <> 125.00
       OR v_amount_paid <> 75.00
       OR v_is_past_due IS DISTINCT FROM true THEN
        RAISE EXCEPTION
            'Past-due partial payment setup failed: status %, balance %, paid %, past_due %',
            v_status, v_balance, v_amount_paid, v_is_past_due;
    END IF;

    -- --------------------------------------------------------
    -- 6. Verify the applied-credit invoice before refresh.
    -- --------------------------------------------------------

    SELECT i.status, b.balance_due, b.amount_credited, b.is_past_due
    INTO v_status, v_balance, v_amount_credited, v_is_past_due
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_credit_invoice_id;

    IF v_status <> 'partially_paid'
       OR v_balance <> 160.00
       OR v_amount_credited <> 40.00
       OR v_is_past_due IS DISTINCT FROM true THEN
        RAISE EXCEPTION
            'Past-due credit setup failed: status %, balance %, credited %, past_due %',
            v_status, v_balance, v_amount_credited, v_is_past_due;
    END IF;

    -- --------------------------------------------------------
    -- 7. Run the overdue refresh.
    -- Only the fully unpaid, past-due invoice should change.
    -- --------------------------------------------------------

    SELECT public.refresh_overdue_invoices()
    INTO v_updated_count;

    IF v_updated_count <> 1 THEN
        RAISE EXCEPTION
            'Overdue refresh count failed: expected 1, received %',
            v_updated_count;
    END IF;

    SELECT status
    INTO v_status
    FROM public.invoices
    WHERE id = v_unpaid_invoice_id
      AND organization_id = v_org_id;

    IF v_status <> 'overdue' THEN
        RAISE EXCEPTION
            'Fully unpaid past-due invoice should be overdue; found %',
            v_status;
    END IF;

    -- Partially paid invoice remains partially_paid and past due.
    SELECT i.status, b.balance_due, b.is_past_due
    INTO v_status, v_balance, v_is_past_due
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_partial_invoice_id;

    IF v_status <> 'partially_paid'
       OR v_balance <> 125.00
       OR v_is_past_due IS DISTINCT FROM true THEN
        RAISE EXCEPTION
            'Past-due partial invoice changed incorrectly: status %, balance %, past_due %',
            v_status, v_balance, v_is_past_due;
    END IF;

    -- Credit-applied invoice also remains partially_paid and past due.
    SELECT i.status, b.balance_due, b.is_past_due
    INTO v_status, v_balance, v_is_past_due
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_credit_invoice_id;

    IF v_status <> 'partially_paid'
       OR v_balance <> 160.00
       OR v_is_past_due IS DISTINCT FROM true THEN
        RAISE EXCEPTION
            'Past-due credit invoice changed incorrectly: status %, balance %, past_due %',
            v_status, v_balance, v_is_past_due;
    END IF;

    -- Future-due invoice remains sent and not past due.
    SELECT i.status, b.is_past_due
    INTO v_status, v_is_past_due
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_future_invoice_id;

    IF v_status <> 'sent'
       OR v_is_past_due IS DISTINCT FROM false THEN
        RAISE EXCEPTION
            'Future-due invoice changed incorrectly: status %, past_due %',
            v_status, v_is_past_due;
    END IF;

    -- --------------------------------------------------------
    -- 8. Verify the refresh is idempotent.
    -- --------------------------------------------------------

    SELECT public.refresh_overdue_invoices()
    INTO v_updated_count;

    IF v_updated_count <> 0 THEN
        RAISE EXCEPTION
            'Second overdue refresh should update 0 invoices; updated %',
            v_updated_count;
    END IF;

    -- --------------------------------------------------------
    -- 9. Verify authenticated users cannot execute the function.
    -- --------------------------------------------------------

    IF has_function_privilege(
        'authenticated',
        'public.refresh_overdue_invoices()',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION
            'Authenticated users unexpectedly have EXECUTE permission on overdue refresh.';
    END IF;

    RAISE NOTICE
        'PASS: Overdue refresh updated only fully unpaid past-due invoices.';
    RAISE NOTICE
        'PASS: Past-due partial invoices retain their status and outstanding balances.';
    RAISE NOTICE
        'PASS: Past-due credit-applied invoices retain their status and outstanding balances.';
    RAISE NOTICE
        'PASS: Future-due invoices remain sent.';
    RAISE NOTICE
        'PASS: Overdue refresh is idempotent and not executable by authenticated users.';
END;
$$;

ROLLBACK;

SELECT 'Runtime Test 10 passed' AS result;
