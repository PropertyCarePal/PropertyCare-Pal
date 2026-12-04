
-- PropertyCare Pal
-- Runtime Test 4: Credit notes and credit applications
-- All test data is rolled back at the end.

BEGIN;

DO $$
DECLARE
    v_org_id uuid;
    v_property_id uuid;

    v_invoice_id uuid;
    v_other_invoice_id uuid;
    v_balance_test_invoice_id uuid;

    v_credit_note_id uuid;
    v_balance_test_credit_id uuid;

    v_application_id uuid;

    v_status text;
    v_balance numeric(12,2);
    v_amount_credited numeric(12,2);


    v_error text;
    v_activity_count integer;
BEGIN
    -- Create temporary organization and property.
    INSERT INTO public.organizations (name)
    VALUES ('Invoice Credit Runtime Test')
    RETURNING id INTO v_org_id;

    INSERT INTO public.properties (
        organization_id,
        name
    )
    VALUES (
        v_org_id,
        'Credit Test Property'
    )
    RETURNING id INTO v_property_id;

    -- --------------------------------------------------------
    -- 1. Create and issue the original $200 customer invoice.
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
        'Credit Test Customer',
        NULL
    )
    RETURNING id INTO v_invoice_id;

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
        'Original invoice service',
        2,
        100.00,
        0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_invoice_id
      AND organization_id = v_org_id;

    -- --------------------------------------------------------
    -- 2. Create a second invoice for relationship testing.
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
        'Credit Test Customer',
        NULL
    )
    RETURNING id INTO v_other_invoice_id;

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
        v_other_invoice_id,
        'Other invoice service',
        2,
        100.00,
        0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_other_invoice_id
      AND organization_id = v_org_id;

    -- --------------------------------------------------------
    -- 3. Create a $100 credit note linked to original invoice.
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
        v_org_id,
        'customer',
        'credit_note',
        v_property_id,
        'Credit Test Customer',
        v_invoice_id,
        NULL
    )
    RETURNING id INTO v_credit_note_id;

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
        v_credit_note_id,
        'Credit note adjustment',
        1,
        100.00,
        0
    );

    -- A draft credit note must not be applicable.
    v_error := NULL;

    BEGIN
        INSERT INTO public.invoice_credit_applications (
            organization_id,
            credit_note_id,
            invoice_id,
            amount
        )
        VALUES (
            v_org_id,
            v_credit_note_id,
            v_invoice_id,
            1.00
        );
    EXCEPTION WHEN OTHERS THEN
        v_error := SQLERRM;
    END;

    IF v_error IS DISTINCT FROM
       'The selected credit note is not available.' THEN
        RAISE EXCEPTION
            'Draft credit note test failed. Actual error: %',
            COALESCE(v_error, 'No error was raised');
    END IF;

    -- Issue the credit note.
    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_credit_note_id
      AND organization_id = v_org_id;

    -- --------------------------------------------------------
    -- 4. Apply $60 and verify balance/status recalculation.
    -- --------------------------------------------------------

    INSERT INTO public.invoice_credit_applications (
        organization_id,
        credit_note_id,
        invoice_id,
        amount
    )
    VALUES (
        v_org_id,
        v_credit_note_id,
        v_invoice_id,
        60.00
    )
    RETURNING id INTO v_application_id;

    SELECT i.status, b.balance_due, b.amount_credited
    INTO v_status, v_balance, v_amount_credited
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_invoice_id;

    IF v_status <> 'partially_paid'
       OR v_balance <> 140.00
       OR v_amount_credited <> 60.00 THEN
        RAISE EXCEPTION
            'Credit application balance test failed. Status: %, balance: %, credited: %',
            v_status, v_balance, v_amount_credited;
    END IF;

    -- --------------------------------------------------------
    -- 5. Reject application exceeding remaining credit value.
    -- Remaining credit note value is $40.
    -- --------------------------------------------------------

    v_error := NULL;

    BEGIN
        INSERT INTO public.invoice_credit_applications (
            organization_id,
            credit_note_id,
            invoice_id,
            amount
        )
        VALUES (
            v_org_id,
            v_credit_note_id,
            v_invoice_id,
            41.00
        );
    EXCEPTION WHEN OTHERS THEN
        v_error := SQLERRM;
    END;

    IF v_error IS DISTINCT FROM
       'Credit application exceeds the remaining credit note value.' THEN
        RAISE EXCEPTION
            'Credit note over-application test failed. Actual error: %',
            COALESCE(v_error, 'No error was raised');
    END IF;

    -- --------------------------------------------------------
    -- 6. Reject applying the credit note to another invoice.
    -- --------------------------------------------------------

    v_error := NULL;

    BEGIN
        INSERT INTO public.invoice_credit_applications (
            organization_id,
            credit_note_id,
            invoice_id,
            amount
        )
        VALUES (
            v_org_id,
            v_credit_note_id,
            v_other_invoice_id,
            10.00
        );
    EXCEPTION WHEN OTHERS THEN
        v_error := SQLERRM;
    END;

    IF v_error IS DISTINCT FROM
       'A credit note can only be applied to its referenced original invoice.' THEN
        RAISE EXCEPTION
            'Wrong-invoice credit test failed. Actual error: %',
            COALESCE(v_error, 'No error was raised');
    END IF;

    -- --------------------------------------------------------
    -- 7. Reject an application exceeding invoice balance.
    -- Create another $200 invoice and $200 credit note.
    -- Record $100 payment, leaving $100 balance.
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
        'Credit Test Customer',
        NULL
    )
    RETURNING id INTO v_balance_test_invoice_id;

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
        v_balance_test_invoice_id,
        'Balance limit invoice service',
        2,
        100.00,
        0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_balance_test_invoice_id
      AND organization_id = v_org_id;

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
        v_balance_test_invoice_id,
        'received',
        100.00,
        'test',
        NULL
    );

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
        'Credit Test Customer',
        v_balance_test_invoice_id,
        NULL
    )
    RETURNING id INTO v_balance_test_credit_id;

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
        v_balance_test_credit_id,
        'Balance limit credit',
        1,
        200.00,
        0
    );

    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_balance_test_credit_id
      AND organization_id = v_org_id;

    v_error := NULL;

    BEGIN
        INSERT INTO public.invoice_credit_applications (
            organization_id,
            credit_note_id,
            invoice_id,
            amount
        )
        VALUES (
            v_org_id,
            v_balance_test_credit_id,
            v_balance_test_invoice_id,
            101.00
        );
    EXCEPTION WHEN OTHERS THEN
        v_error := SQLERRM;
    END;

    IF v_error IS DISTINCT FROM
       'Credit application exceeds the remaining invoice balance.' THEN
        RAISE EXCEPTION
            'Invoice over-application test failed. Actual error: %',
            COALESCE(v_error, 'No error was raised');
    END IF;

    -- --------------------------------------------------------
    -- 8. Reject voiding an application without a reason.
    -- --------------------------------------------------------

    v_error := NULL;

    BEGIN
        UPDATE public.invoice_credit_applications
        SET status = 'void'
        WHERE id = v_application_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_error := SQLERRM;
    END;

    IF v_error IS DISTINCT FROM
       'A credit application may only be voided with a reason.' THEN
        RAISE EXCEPTION
            'Void-without-reason test failed. Actual error: %',
            COALESCE(v_error, 'No error was raised');
    END IF;

    -- --------------------------------------------------------
    -- 9. Void the application with a reason.
    -- --------------------------------------------------------

    UPDATE public.invoice_credit_applications
    SET status = 'void',
        void_reason = 'Runtime test reversal'
    WHERE id = v_application_id
      AND organization_id = v_org_id;

    SELECT i.status, b.balance_due, b.amount_credited
    INTO v_status, v_balance, v_amount_credited
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_invoice_id;

    IF v_status <> 'sent'
       OR v_balance <> 200.00
       OR v_amount_credited <> 0.00 THEN
        RAISE EXCEPTION
            'Credit reversal test failed. Status: %, balance: %, credited: %',
            v_status, v_balance, v_amount_credited;
    END IF;

    -- --------------------------------------------------------
    -- 10. Reject deleting a credit application.
    -- --------------------------------------------------------

    v_error := NULL;

    BEGIN
        DELETE FROM public.invoice_credit_applications
        WHERE id = v_application_id
          AND organization_id = v_org_id;
    EXCEPTION WHEN OTHERS THEN
        v_error := SQLERRM;
    END;

    IF v_error IS DISTINCT FROM
       'Credit applications cannot be deleted. Void the application instead.' THEN
        RAISE EXCEPTION
            'Credit application delete test failed. Actual error: %',
            COALESCE(v_error, 'No error was raised');
    END IF;

    -- --------------------------------------------------------
    -- 11. Verify credit activity history.
    -- --------------------------------------------------------

    SELECT count(*)
    INTO v_activity_count
    FROM public.invoice_activity
    WHERE organization_id = v_org_id
      AND invoice_id = v_invoice_id
      AND activity_type IN ('credit_applied', 'credit_voided');

    IF v_activity_count <> 2 THEN
        RAISE EXCEPTION
            'Credit activity history test failed. Expected 2 events, found %.',
            v_activity_count;
    END IF;

    RAISE NOTICE
        'PASS: Credit notes, applications, balance recalculation, validation, voiding, delete protection, and activity history.';
END;
$$;

ROLLBACK;

SELECT 'Invoice credit runtime tests passed.' AS result;
