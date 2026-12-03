
-- PropertyCare Pal
-- Runtime Test 3: Invoice payments and balance calculations
-- All test data is rolled back at the end.

BEGIN;

DO $$
DECLARE
    v_org_id uuid;
    v_property_id uuid;
    v_invoice_id uuid;
    v_item_id uuid;
    v_payment_1_id uuid;
    v_payment_2_id uuid;

    v_status text;
    v_balance numeric(12,2);
    v_amount_paid numeric(12,2);
    v_error text;
BEGIN
    -- Create temporary organization and property.
    INSERT INTO public.organizations (name)
    VALUES ('Invoice Payment Runtime Test')
    RETURNING id INTO v_org_id;

    INSERT INTO public.properties (
        organization_id,
        name
    )
    VALUES (
        v_org_id,
        'Payment Test Property'
    )
    RETURNING id INTO v_property_id;

    -- Create a customer invoice.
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
        'Payment Test Customer',
        NULL
    )
    RETURNING id INTO v_invoice_id;

    -- Add a $200 line item.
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
        'Payment test service',
        2,
        100.00,
        0
    )
    RETURNING id INTO v_item_id;

    -- Issue the invoice.
    UPDATE public.invoices
    SET status = 'sent'
    WHERE id = v_invoice_id
      AND organization_id = v_org_id;

    -- Record the first partial payment of $75.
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
        75.00,
        'test',
        NULL
    )
    RETURNING id INTO v_payment_1_id;

    -- Verify partial payment and remaining balance.
    SELECT i.status, b.balance_due, b.amount_paid
    INTO v_status, v_balance, v_amount_paid
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_invoice_id;

    IF v_status <> 'partially_paid'
       OR v_amount_paid <> 75.00
       OR v_balance <> 125.00 THEN
        RAISE EXCEPTION
            'Partial payment incorrect: status %, paid %, balance %',
            v_status, v_amount_paid, v_balance;
    END IF;

    RAISE NOTICE
        'PASS: Partial payment: paid $%, balance $%',
        v_amount_paid, v_balance;

    -- Record the remaining $125.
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
        125.00,
        'test',
        NULL
    )
    RETURNING id INTO v_payment_2_id;

    -- Verify fully paid invoice.
    SELECT i.status, b.balance_due, b.amount_paid
    INTO v_status, v_balance, v_amount_paid
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_invoice_id;

    IF v_status <> 'paid'
       OR v_amount_paid <> 200.00
       OR v_balance <> 0 THEN
        RAISE EXCEPTION
            'Full payment incorrect: status %, paid %, balance %',
            v_status, v_amount_paid, v_balance;
    END IF;

    RAISE NOTICE
        'PASS: Full payment: paid $%, balance $%',
        v_amount_paid, v_balance;

    -- Void the second payment with a reason.
    UPDATE public.invoice_payments
    SET status = 'void',
        void_reason = 'Runtime test void'
    WHERE id = v_payment_2_id
      AND organization_id = v_org_id;

    -- Verify balance and status recalculate after voiding.
    SELECT i.status, b.balance_due, b.amount_paid
    INTO v_status, v_balance, v_amount_paid
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_invoice_id;

    IF v_status <> 'partially_paid'
       OR v_amount_paid <> 75.00
       OR v_balance <> 125.00 THEN
        RAISE EXCEPTION
            'Void recalculation incorrect: status %, paid %, balance %',
            v_status, v_amount_paid, v_balance;
    END IF;

    RAISE NOTICE
        'PASS: Voided payment excluded: paid $%, balance $%',
        v_amount_paid, v_balance;

    -- Verify an overpayment is rejected.
    BEGIN
        INSERT INTO public.invoice_payments (
            organization_id,
            invoice_id,
            payment_type,
            amount,
            recorded_by
        )
        VALUES (
            v_org_id,
            v_invoice_id,
            'received',
            126.00,
            NULL
        );

        RAISE EXCEPTION 'Expected overpayment to be rejected.';
    EXCEPTION
        WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;

            IF v_error NOT LIKE 'Payment exceeds the remaining invoice balance.%' THEN
                RAISE EXCEPTION
                    'Unexpected overpayment test result: %', v_error;
            END IF;
    END;

    RAISE NOTICE 'PASS: Overpayment correctly rejected.';

    -- Verify recorded payments cannot be deleted.
    BEGIN
        DELETE FROM public.invoice_payments
        WHERE id = v_payment_1_id
          AND organization_id = v_org_id;

        RAISE EXCEPTION 'Expected payment deletion to be rejected.';
    EXCEPTION
        WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;

            IF v_error <> 'Payments cannot be deleted. Void the payment instead.' THEN
                RAISE EXCEPTION
                    'Unexpected payment deletion test result: %', v_error;
            END IF;
    END;

    RAISE NOTICE 'PASS: Payment deletion correctly rejected.';

    -- Void the first payment with a reason.
    UPDATE public.invoice_payments
    SET status = 'void',
        void_reason = 'Runtime test void'
    WHERE id = v_payment_1_id
      AND organization_id = v_org_id;

    -- Verify all payments are now void and the invoice is sent again.
    SELECT i.status, b.balance_due, b.amount_paid
    INTO v_status, v_balance, v_amount_paid
    FROM public.invoices i
    JOIN public.invoice_balances b
      ON b.invoice_id = i.id
     AND b.organization_id = i.organization_id
    WHERE i.id = v_invoice_id;

    IF v_status <> 'sent'
       OR v_amount_paid <> 0
       OR v_balance <> 200.00 THEN
        RAISE EXCEPTION
            'Final void recalculation incorrect: status %, paid %, balance %',
            v_status, v_amount_paid, v_balance;
    END IF;

    RAISE NOTICE
        'PASS: All payments voided: status %, balance $%',
        v_status, v_balance;

    -- Verify a voided payment cannot be changed again.
    BEGIN
        UPDATE public.invoice_payments
        SET amount = 50.00
        WHERE id = v_payment_2_id
          AND organization_id = v_org_id;

        RAISE EXCEPTION 'Expected modification of voided payment to be rejected.';
    EXCEPTION
        WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;

            IF v_error <> 'A voided payment cannot be changed.' THEN
                RAISE EXCEPTION
                    'Unexpected voided payment test result: %', v_error;
            END IF;
    END;

    RAISE NOTICE 'PASS: Voided payment cannot be modified again.';

    RAISE NOTICE
        'PASS: Invoice payment and balance runtime tests completed.';
END;
$$;

-- Remove all temporary test data.
ROLLBACK;

SELECT 'PASS: Invoice payment runtime test completed and rolled back.' AS result;
