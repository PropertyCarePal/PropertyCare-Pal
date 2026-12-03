
-- PropertyCare Pal
-- Runtime Test 2: Invoice line items and automatic totals
-- All test data is rolled back at the end.

BEGIN;

DO $$
DECLARE
    v_org_id uuid;
    v_property_id uuid;
    v_invoice_id uuid;
    v_item_1_id uuid;
    v_item_2_id uuid;

    v_subtotal numeric(12,2);
    v_tax_total numeric(12,2);
    v_total numeric(12,2);
BEGIN
    -- Create a temporary organization and property.
    INSERT INTO public.organizations (name)
    VALUES ('Invoice Line Item Runtime Test')
    RETURNING id INTO v_org_id;

    INSERT INTO public.properties (
        organization_id,
        name
    )
    VALUES (
        v_org_id,
        'Line Item Test Property'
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
        'Line Item Test Customer',
        NULL
    )
    RETURNING id INTO v_invoice_id;

    -- Add first line item: 2 x $125.00, 10% tax.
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
        'First test service',
        2,
        125.00,
        10.0000
    )
    RETURNING id INTO v_item_1_id;

    -- Add second line item: 3 x $15.00, 10% tax.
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
        'Second test service',
        3,
        15.00,
        10.0000
    )
    RETURNING id INTO v_item_2_id;

    -- Verify initial automatic calculations.
    SELECT subtotal, tax_total, total_amount
    INTO v_subtotal, v_tax_total, v_total
    FROM public.invoices
    WHERE id = v_invoice_id;

    IF v_subtotal <> 295.00
       OR v_tax_total <> 29.50
       OR v_total <> 324.50 THEN
        RAISE EXCEPTION
            'Initial totals incorrect: subtotal %, tax %, total %',
            v_subtotal, v_tax_total, v_total;
    END IF;

    RAISE NOTICE 'PASS: Initial totals: subtotal $%, tax $%, total $%',
        v_subtotal, v_tax_total, v_total;

    -- Update first item from $125 to $150 per unit.
    UPDATE public.invoice_items
    SET unit_price = 150.00
    WHERE id = v_item_1_id
      AND organization_id = v_org_id;

    -- Verify totals automatically recalculate after update.
    SELECT subtotal, tax_total, total_amount
    INTO v_subtotal, v_tax_total, v_total
    FROM public.invoices
    WHERE id = v_invoice_id;

    IF v_subtotal <> 345.00
       OR v_tax_total <> 34.50
       OR v_total <> 379.50 THEN
        RAISE EXCEPTION
            'Updated totals incorrect: subtotal %, tax %, total %',
            v_subtotal, v_tax_total, v_total;
    END IF;

    RAISE NOTICE 'PASS: Updated totals: subtotal $%, tax $%, total $%',
        v_subtotal, v_tax_total, v_total;

    -- Delete the second item.
    DELETE FROM public.invoice_items
    WHERE id = v_item_2_id
      AND organization_id = v_org_id;

    -- Verify totals automatically recalculate after deletion.
    SELECT subtotal, tax_total, total_amount
    INTO v_subtotal, v_tax_total, v_total
    FROM public.invoices
    WHERE id = v_invoice_id;

    IF v_subtotal <> 300.00
       OR v_tax_total <> 30.00
       OR v_total <> 330.00 THEN
        RAISE EXCEPTION
            'Deleted-item totals incorrect: subtotal %, tax %, total %',
            v_subtotal, v_tax_total, v_total;
    END IF;

    RAISE NOTICE 'PASS: Totals after deletion: subtotal $%, tax $%, total $%',
        v_subtotal, v_tax_total, v_total;

    RAISE NOTICE 'PASS: Invoice line-item calculations and automatic recalculation verified.';
END;
$$;

-- Remove all temporary test data.
ROLLBACK;

SELECT 'PASS: Invoice line-item runtime test completed and rolled back.' AS result;
