DO $$
DECLARE
    v_asset_id uuid;
    v_work_order_id uuid := 'aaaaaaaa-0003-4000-8000-000000000003';
BEGIN
    -- Existing work orders must remain unlinked.
    SELECT asset_id
    INTO v_asset_id
    FROM public.work_orders
    WHERE id = v_work_order_id;

    IF NOT FOUND OR v_asset_id IS NOT NULL THEN
        RAISE EXCEPTION 'Existing work order was not preserved as unlinked.';
    END IF;

    -- A work order may link to an asset on its own property.
    UPDATE public.work_orders
    SET asset_id = 'aaaaaaaa-0002-4000-8000-000000000002'
    WHERE id = v_work_order_id;

    IF NOT EXISTS (
        SELECT 1
        FROM public.work_orders
        WHERE id = v_work_order_id
          AND asset_id = 'aaaaaaaa-0002-4000-8000-000000000002'
    ) THEN
        RAISE EXCEPTION 'Valid same-property asset link was not saved.';
    END IF;

    -- An asset from another property in the same organization must fail.
    BEGIN
        UPDATE public.work_orders
        SET asset_id = 'aaaaaaaa-0005-4000-8000-000000000005'
        WHERE id = v_work_order_id;

        RAISE EXCEPTION 'Cross-property asset link was unexpectedly accepted.';
    EXCEPTION
        WHEN foreign_key_violation THEN
            NULL;
    END;

    -- An asset from another organization must fail.
    BEGIN
        UPDATE public.work_orders
        SET asset_id = 'bbbbbbbb-0002-4000-8000-000000000002'
        WHERE id = v_work_order_id;

        RAISE EXCEPTION 'Cross-organization asset link was unexpectedly accepted.';
    EXCEPTION
        WHEN foreign_key_violation THEN
            NULL;
    END;

    -- Both rejected updates must leave the original valid link intact.
    IF NOT EXISTS (
        SELECT 1
        FROM public.work_orders
        WHERE id = v_work_order_id
          AND asset_id = 'aaaaaaaa-0002-4000-8000-000000000002'
    ) THEN
        RAISE EXCEPTION 'A rejected link attempt changed the existing valid link.';
    END IF;

    -- Deleting the asset must clear only asset_id and preserve the work order.
    DELETE FROM public.assets
    WHERE id = 'aaaaaaaa-0002-4000-8000-000000000002';

    IF NOT EXISTS (
        SELECT 1
        FROM public.work_orders
        WHERE id = v_work_order_id
          AND asset_id IS NULL
          AND organization_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
          AND property_id = 'aaaaaaaa-0001-4000-8000-000000000001'
          AND title = 'Existing Unlinked Work Order'
    ) THEN
        RAISE EXCEPTION 'Deleting an asset did not preserve the work order and clear its asset link.';
    END IF;

    RAISE NOTICE 'PASS: Existing work orders remain unlinked.';
    RAISE NOTICE 'PASS: Same-property asset linking succeeds.';
    RAISE NOTICE 'PASS: Cross-property asset linking is rejected.';
    RAISE NOTICE 'PASS: Cross-organization asset linking is rejected.';
    RAISE NOTICE 'PASS: Asset deletion preserves the work order and clears asset_id.';
END
$$;
