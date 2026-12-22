BEGIN;

-- Link repair work orders to assets without changing existing work orders.
-- The composite foreign key ensures the asset belongs to the same
-- organization and property as the work order.

-- Confirm the expected tables and columns exist before changing anything.
DO $$
BEGIN
    IF to_regclass('public.assets') IS NULL THEN
        RAISE EXCEPTION 'Required table public.assets does not exist.';
    END IF;

    IF to_regclass('public.work_orders') IS NULL THEN
        RAISE EXCEPTION 'Required table public.work_orders does not exist.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = 'assets'
          AND column_name IN ('id', 'organization_id', 'property_id')
        GROUP BY table_name
        HAVING COUNT(*) = 3
    ) THEN
        RAISE EXCEPTION 'The assets table is missing one or more required columns.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = 'work_orders'
          AND column_name IN ('organization_id', 'property_id')
        GROUP BY table_name
        HAVING COUNT(*) = 2
    ) THEN
        RAISE EXCEPTION 'The work_orders table is missing required organization/property columns.';
    END IF;
END
$$;

-- A composite unique index is required as the target of the composite FK.
CREATE UNIQUE INDEX assets_id_organization_property_unique
    ON public.assets (id, organization_id, property_id);

-- Nullable so existing and ordinary work orders remain unlinked.
ALTER TABLE public.work_orders
    ADD COLUMN asset_id uuid;

CREATE INDEX work_orders_asset_id_idx
    ON public.work_orders (asset_id)
    WHERE asset_id IS NOT NULL;

-- Preserve the work order if its asset is deleted by clearing only asset_id.
ALTER TABLE public.work_orders
    ADD CONSTRAINT work_orders_asset_org_property_fkey
    FOREIGN KEY (asset_id, organization_id, property_id)
    REFERENCES public.assets (id, organization_id, property_id)
    ON DELETE SET NULL (asset_id);

COMMIT;
