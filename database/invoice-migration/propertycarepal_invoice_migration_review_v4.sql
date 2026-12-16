-- ============================================================
-- PROPERTYCARE PAL - INVOICE MODULE DATABASE MIGRATION
-- Consolidated corrected review draft v4 - NOT YET EXECUTED
--
-- IMPORTANT:
-- 1. Review this entire file before running it.
-- 2. Take a Supabase backup first.
-- 3. Run as one migration, not as separate sections.
-- 4. This migration assumes the existing public tables:
--    organizations, profiles, properties, work_orders, vendors,
--    client_properties, and Supabase Storage.
-- 5. Existing profile roles are 'Admin' and 'Client'.
-- 6. This migration is a one-time migration; do not rerun after commit.
-- 7. Review the preflight checks and test in a separate Supabase project first.
-- 8. Monthly/quarterly/annual schedules preserve the original day-of-month anchor.
--
-- The script intentionally does not create or modify UI code.
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- 0. Preflight checks. Abort before changes if assumptions fail.
-- ------------------------------------------------------------
DO $$
BEGIN
    IF to_regclass('public.organizations') IS NULL
       OR to_regclass('public.profiles') IS NULL
       OR to_regclass('public.properties') IS NULL
       OR to_regclass('public.work_orders') IS NULL
       OR to_regclass('public.vendors') IS NULL
       OR to_regclass('public.client_properties') IS NULL
    THEN
        RAISE EXCEPTION
            'Invoice migration stopped: one or more required existing tables are missing.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name = 'profiles'
          AND column_name = 'role'
    ) THEN
        RAISE EXCEPTION
            'Invoice migration stopped: profiles.role is missing.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.work_orders w
        LEFT JOIN public.properties p
          ON p.id = w.property_id
         AND p.organization_id = w.organization_id
        WHERE p.id IS NULL
    ) THEN
        RAISE EXCEPTION
            'Invoice migration stopped: a work order has a missing or cross-organization property.';
    END IF;
END $$;

-- ------------------------------------------------------------
-- 1. Composite keys and organization-safe work order property FK
-- ------------------------------------------------------------
CREATE UNIQUE INDEX IF NOT EXISTS profiles_id_organization_unique
    ON public.profiles (id, organization_id);

CREATE UNIQUE INDEX IF NOT EXISTS work_orders_id_organization_unique
    ON public.work_orders (id, organization_id);

-- Existing properties and vendors composite unique indexes were
-- verified during preflight. This also makes the migration resilient
-- if the index names differ but the required key is absent.
CREATE UNIQUE INDEX IF NOT EXISTS properties_id_organization_unique
    ON public.properties (id, organization_id);

CREATE UNIQUE INDEX IF NOT EXISTS vendors_id_organization_id_key
    ON public.vendors (id, organization_id);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'work_orders_property_org_fkey'
          AND conrelid = 'public.work_orders'::regclass
    ) THEN
        ALTER TABLE public.work_orders
            ADD CONSTRAINT work_orders_property_org_fkey
            FOREIGN KEY (property_id, organization_id)
            REFERENCES public.properties (id, organization_id);
    END IF;
END $$;

-- ------------------------------------------------------------
-- 2. Invoice numbering counters
-- ------------------------------------------------------------
CREATE TABLE public.invoice_number_counters (
    organization_id uuid NOT NULL
        REFERENCES public.organizations(id) ON DELETE RESTRICT,
    direction text NOT NULL
        CHECK (direction IN ('customer', 'vendor')),
    next_number bigint NOT NULL DEFAULT 1
        CHECK (next_number > 0),
    PRIMARY KEY (organization_id, direction)
);

-- ------------------------------------------------------------
-- 3. Invoices
-- ------------------------------------------------------------
CREATE TABLE public.invoices (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL
        REFERENCES public.organizations(id) ON DELETE RESTRICT,

    invoice_number text NOT NULL,

    direction text NOT NULL
        CHECK (direction IN ('customer', 'vendor')),
    document_type text NOT NULL DEFAULT 'invoice'
        CHECK (document_type IN ('invoice', 'credit_note')),
    source text NOT NULL DEFAULT 'manual'
        CHECK (source IN ('manual', 'work_order', 'recurring')),
    status text NOT NULL DEFAULT 'draft'
        CHECK (status IN (
            'draft', 'approved', 'sent', 'partially_paid',
            'paid', 'overdue', 'void'
        )),

    property_id uuid,
    work_order_id uuid,
    client_profile_id uuid,
    vendor_id uuid,
    related_invoice_id uuid,

    -- Snapshot billing details; later edits to property/profile
    -- records do not rewrite historical invoices.
    billing_name text,
    billing_email text,
    billing_phone text,
    billing_address text,

    -- Vendor identity and vendor's own invoice number.
    vendor_name text,
    vendor_original_invoice_number text,

    invoice_date date NOT NULL DEFAULT CURRENT_DATE,
    due_date date,

    subtotal numeric(12,2) NOT NULL DEFAULT 0 CHECK (subtotal >= 0),
    tax_total numeric(12,2) NOT NULL DEFAULT 0 CHECK (tax_total >= 0),
    total_amount numeric(12,2) NOT NULL DEFAULT 0 CHECK (total_amount >= 0),

    notes text,
    internal_notes text,
    void_reason text,

    created_by uuid DEFAULT auth.uid(),
    approved_by uuid,
    approved_at timestamptz,
    sent_at timestamptz,
    voided_at timestamptz,

    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT invoices_id_org_unique UNIQUE (id, organization_id),
    CONSTRAINT invoices_org_number_unique UNIQUE (organization_id, invoice_number),

    CONSTRAINT invoices_property_org_fkey
        FOREIGN KEY (property_id, organization_id)
        REFERENCES public.properties (id, organization_id),
    CONSTRAINT invoices_work_order_org_fkey
        FOREIGN KEY (work_order_id, organization_id)
        REFERENCES public.work_orders (id, organization_id),
    CONSTRAINT invoices_client_org_fkey
        FOREIGN KEY (client_profile_id, organization_id)
        REFERENCES public.profiles (id, organization_id),
    CONSTRAINT invoices_vendor_org_fkey
        FOREIGN KEY (vendor_id, organization_id)
        REFERENCES public.vendors (id, organization_id),
    CONSTRAINT invoices_creator_org_fkey
        FOREIGN KEY (created_by, organization_id)
        REFERENCES public.profiles (id, organization_id),
    CONSTRAINT invoices_approver_org_fkey
        FOREIGN KEY (approved_by, organization_id)
        REFERENCES public.profiles (id, organization_id),
    CONSTRAINT invoices_related_invoice_org_fkey
        FOREIGN KEY (related_invoice_id, organization_id)
        REFERENCES public.invoices (id, organization_id),

    CONSTRAINT invoices_credit_note_customer_check
        CHECK (document_type <> 'credit_note' OR direction = 'customer'),
    CONSTRAINT invoices_customer_property_check
        CHECK (direction <> 'customer' OR property_id IS NOT NULL),
    CONSTRAINT invoices_credit_note_link_check
        CHECK (
            (document_type = 'credit_note' AND related_invoice_id IS NOT NULL)
            OR (document_type = 'invoice' AND related_invoice_id IS NULL)
        ),
    CONSTRAINT invoices_work_order_source_check
        CHECK (
            source <> 'work_order'
            OR (direction = 'customer' AND document_type = 'invoice'
                AND work_order_id IS NOT NULL)
        ),
    CONSTRAINT invoices_recurring_source_check
        CHECK (source <> 'recurring' OR direction = 'customer'),
    CONSTRAINT invoices_customer_billing_name_check
        CHECK (direction <> 'customer' OR nullif(btrim(billing_name), '') IS NOT NULL),
    CONSTRAINT invoices_vendor_name_check
        CHECK (direction <> 'vendor' OR nullif(btrim(vendor_name), '') IS NOT NULL),
    CONSTRAINT invoices_void_reason_check
        CHECK (status <> 'void' OR nullif(btrim(void_reason), '') IS NOT NULL)
);

CREATE INDEX invoices_org_property_date_idx
    ON public.invoices (organization_id, property_id, invoice_date DESC);
CREATE INDEX invoices_org_status_idx
    ON public.invoices (organization_id, status);
CREATE INDEX invoices_customer_sent_due_date_idx
    ON public.invoices (due_date)
    WHERE direction = 'customer'
      AND status = 'sent'
      AND due_date IS NOT NULL;
CREATE INDEX invoices_org_client_idx
    ON public.invoices (organization_id, client_profile_id);
CREATE INDEX invoices_org_vendor_idx
    ON public.invoices (organization_id, vendor_id);
CREATE INDEX invoices_org_work_order_idx
    ON public.invoices (organization_id, work_order_id);

-- A work order can have at most one generated customer invoice.
-- Manual invoices and credit notes are not covered by this constraint.
CREATE UNIQUE INDEX invoices_one_generated_customer_invoice_per_work_order
    ON public.invoices (organization_id, work_order_id)
    WHERE source = 'work_order'
      AND direction = 'customer'
      AND document_type = 'invoice'
      AND work_order_id IS NOT NULL
      AND status <> 'void';

-- ------------------------------------------------------------
-- 4. Number assignment and invoice identity protection
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.assign_invoice_number()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_number bigint;
    v_prefix text;
BEGIN
    v_prefix := CASE
        WHEN NEW.direction = 'customer' THEN 'INV-'
        ELSE 'VEN-'
    END;

    INSERT INTO public.invoice_number_counters (
        organization_id, direction, next_number
    )
    VALUES (NEW.organization_id, NEW.direction, 2)
    ON CONFLICT (organization_id, direction)
    DO UPDATE SET
        next_number = public.invoice_number_counters.next_number + 1
    RETURNING next_number - 1 INTO v_number;

    NEW.invoice_number := v_prefix || lpad(v_number::text, 5, '0');
    RETURN NEW;
END;
$$;

CREATE TRIGGER invoices_assign_number
BEFORE INSERT ON public.invoices
FOR EACH ROW
EXECUTE FUNCTION public.assign_invoice_number();

CREATE OR REPLACE FUNCTION public.protect_invoice_identity()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
       OR NEW.invoice_number IS DISTINCT FROM OLD.invoice_number
       OR NEW.direction IS DISTINCT FROM OLD.direction
       OR NEW.document_type IS DISTINCT FROM OLD.document_type
       OR NEW.source IS DISTINCT FROM OLD.source
       OR NEW.created_by IS DISTINCT FROM OLD.created_by
       OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
       OR NEW.approved_at IS DISTINCT FROM OLD.approved_at
       OR NEW.sent_at IS DISTINCT FROM OLD.sent_at
       OR NEW.voided_at IS DISTINCT FROM OLD.voided_at
    THEN
        RAISE EXCEPTION
            'Invoice identity, numbering, direction, document type, and source cannot be changed.';
    END IF;

    IF OLD.status <> 'draft' THEN
        IF NEW.property_id IS DISTINCT FROM OLD.property_id
           OR NEW.work_order_id IS DISTINCT FROM OLD.work_order_id
           OR NEW.client_profile_id IS DISTINCT FROM OLD.client_profile_id
           OR NEW.vendor_id IS DISTINCT FROM OLD.vendor_id
           OR NEW.related_invoice_id IS DISTINCT FROM OLD.related_invoice_id
           OR NEW.billing_name IS DISTINCT FROM OLD.billing_name
           OR NEW.billing_email IS DISTINCT FROM OLD.billing_email
           OR NEW.billing_phone IS DISTINCT FROM OLD.billing_phone
           OR NEW.billing_address IS DISTINCT FROM OLD.billing_address
           OR NEW.vendor_name IS DISTINCT FROM OLD.vendor_name
           OR NEW.vendor_original_invoice_number IS DISTINCT FROM OLD.vendor_original_invoice_number
           OR NEW.invoice_date IS DISTINCT FROM OLD.invoice_date
           OR NEW.due_date IS DISTINCT FROM OLD.due_date
           OR NEW.subtotal IS DISTINCT FROM OLD.subtotal
           OR NEW.tax_total IS DISTINCT FROM OLD.tax_total
           OR NEW.total_amount IS DISTINCT FROM OLD.total_amount
        THEN
            RAISE EXCEPTION
                'Issued invoice financial details are locked. Use a credit note or correction workflow.';
        END IF;
    END IF;

    IF OLD.status = 'void' AND NEW IS DISTINCT FROM OLD THEN
        RAISE EXCEPTION 'A voided invoice cannot be changed.';
    END IF;

    IF NEW.status = 'void'
       AND OLD.status <> 'void'
       AND nullif(btrim(NEW.void_reason), '') IS NULL
    THEN
        RAISE EXCEPTION 'A reason is required to void an invoice.';
    END IF;

    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

CREATE TRIGGER invoices_protect_identity
BEFORE UPDATE ON public.invoices
FOR EACH ROW
EXECUTE FUNCTION public.protect_invoice_identity();

CREATE OR REPLACE FUNCTION public.prevent_invoice_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    RAISE EXCEPTION 'Invoices cannot be deleted. Void the invoice instead.';
END;
$$;

CREATE TRIGGER invoices_no_delete
BEFORE DELETE ON public.invoices
FOR EACH ROW
EXECUTE FUNCTION public.prevent_invoice_delete();

-- Validate customer/client/work-order/credit-note relationships.
CREATE OR REPLACE FUNCTION public.validate_invoice_relationships()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_original_property uuid;
    v_original_client uuid;
    v_original_direction text;
    v_original_type text;
    v_original_status text;
    v_work_order_property uuid;
    v_work_order_status text;
    v_work_order_completed_at timestamptz;
BEGIN
    IF TG_OP = 'INSERT' AND auth.uid() IS NOT NULL THEN
        NEW.created_by := auth.uid();
    END IF;

    IF NEW.direction = 'customer' AND NEW.client_profile_id IS NOT NULL
       AND NOT EXISTS (
           SELECT 1
           FROM public.client_properties cp
           WHERE cp.organization_id = NEW.organization_id
             AND cp.profile_id = NEW.client_profile_id
             AND cp.property_id = NEW.property_id
       ) THEN
        RAISE EXCEPTION 'The selected client is not assigned to this property.';
    END IF;

    IF NEW.work_order_id IS NOT NULL THEN
        SELECT property_id, status, completed_at
        INTO v_work_order_property, v_work_order_status, v_work_order_completed_at
        FROM public.work_orders
        WHERE id = NEW.work_order_id
          AND organization_id = NEW.organization_id;

        IF NOT FOUND OR v_work_order_property IS DISTINCT FROM NEW.property_id THEN
            RAISE EXCEPTION 'The work order does not belong to this invoice property.';
        END IF;

        IF NEW.source = 'work_order'
           AND lower(coalesce(v_work_order_status, '')) <> 'completed'
           AND v_work_order_completed_at IS NULL THEN
            RAISE EXCEPTION 'A work-order invoice draft can only be created from a completed work order.';
        END IF;
    END IF;

    IF NEW.document_type = 'credit_note' THEN
        SELECT property_id, client_profile_id, direction, document_type, status
        INTO v_original_property, v_original_client, v_original_direction, v_original_type, v_original_status
        FROM public.invoices
        WHERE id = NEW.related_invoice_id
          AND organization_id = NEW.organization_id;

        IF NOT FOUND
           OR v_original_direction <> 'customer'
           OR v_original_type <> 'invoice'
           OR v_original_status NOT IN ('sent', 'partially_paid', 'paid', 'overdue')
           OR v_original_property IS DISTINCT FROM NEW.property_id
           OR v_original_client IS DISTINCT FROM NEW.client_profile_id THEN
            RAISE EXCEPTION 'A credit note must reference the original customer invoice for the same property and client.';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER invoices_validate_relationships
BEFORE INSERT OR UPDATE OF organization_id, direction, document_type, source,
    property_id, work_order_id, client_profile_id, related_invoice_id
ON public.invoices
FOR EACH ROW
EXECUTE FUNCTION public.validate_invoice_relationships();

-- ------------------------------------------------------------
-- 5. Invoice items and automatic totals
-- ------------------------------------------------------------
CREATE TABLE public.invoice_items (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL,
    invoice_id uuid NOT NULL,
    description text NOT NULL,
    quantity numeric(12,3) NOT NULL DEFAULT 1 CHECK (quantity > 0),
    unit_price numeric(12,2) NOT NULL DEFAULT 0 CHECK (unit_price >= 0),
    tax_rate numeric(7,4) NOT NULL DEFAULT 0
        CHECK (tax_rate >= 0 AND tax_rate <= 100),
    line_subtotal numeric(12,2)
        GENERATED ALWAYS AS (round(quantity * unit_price, 2)) STORED,
    tax_amount numeric(12,2)
        GENERATED ALWAYS AS (
            round(quantity * unit_price * tax_rate / 100, 2)
        ) STORED,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT invoice_items_invoice_org_fkey
        FOREIGN KEY (invoice_id, organization_id)
        REFERENCES public.invoices (id, organization_id)
        ON DELETE RESTRICT
);

CREATE INDEX invoice_items_invoice_idx
    ON public.invoice_items (organization_id, invoice_id);

CREATE OR REPLACE FUNCTION public.guard_invoice_item_changes()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_invoice_id uuid;
    v_org_id uuid;
    v_status text;
BEGIN
    IF TG_OP = 'UPDATE'
       AND (
           OLD.invoice_id IS DISTINCT FROM NEW.invoice_id
           OR OLD.organization_id IS DISTINCT FROM NEW.organization_id
       )
    THEN
        RAISE EXCEPTION 'Invoice line items cannot be moved between invoices.';
    END IF;

    IF TG_OP = 'DELETE' THEN
        v_invoice_id := OLD.invoice_id;
        v_org_id := OLD.organization_id;
    ELSE
        v_invoice_id := NEW.invoice_id;
        v_org_id := NEW.organization_id;
    END IF;

    SELECT status INTO v_status
    FROM public.invoices
    WHERE id = v_invoice_id
      AND organization_id = v_org_id
    FOR UPDATE;

    IF NOT FOUND OR v_status <> 'draft' THEN
        RAISE EXCEPTION 'Line items can only be changed on draft invoices.';
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER invoice_items_guard
BEFORE INSERT OR UPDATE OR DELETE ON public.invoice_items
FOR EACH ROW EXECUTE FUNCTION public.guard_invoice_item_changes();

CREATE OR REPLACE FUNCTION public.recalculate_invoice_totals()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_invoice_id uuid;
    v_org_id uuid;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_invoice_id := OLD.invoice_id;
        v_org_id := OLD.organization_id;
    ELSE
        v_invoice_id := NEW.invoice_id;
        v_org_id := NEW.organization_id;
    END IF;

    UPDATE public.invoices i
    SET subtotal = x.subtotal,
        tax_total = x.tax_total,
        total_amount = x.subtotal + x.tax_total,
        updated_at = now()
    FROM (
        SELECT
            COALESCE(SUM(line_subtotal), 0)::numeric(12,2) AS subtotal,
            COALESCE(SUM(tax_amount), 0)::numeric(12,2) AS tax_total
        FROM public.invoice_items
        WHERE invoice_id = v_invoice_id
          AND organization_id = v_org_id
    ) x
    WHERE i.id = v_invoice_id
      AND i.organization_id = v_org_id;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER invoice_items_totals
AFTER INSERT OR UPDATE OR DELETE ON public.invoice_items
FOR EACH ROW EXECUTE FUNCTION public.recalculate_invoice_totals();

-- ------------------------------------------------------------
-- 6. Payments
-- ------------------------------------------------------------
CREATE TABLE public.invoice_payments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL,
    invoice_id uuid NOT NULL,
    payment_type text NOT NULL CHECK (payment_type IN ('received', 'paid')),
    amount numeric(12,2) NOT NULL CHECK (amount > 0),
    payment_date date NOT NULL DEFAULT CURRENT_DATE,
    payment_method text,
    reference_number text,
    notes text,
    status text NOT NULL DEFAULT 'recorded'
        CHECK (status IN ('recorded', 'void')),
    void_reason text,
    recorded_by uuid DEFAULT auth.uid(),
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT invoice_payments_invoice_org_fkey
        FOREIGN KEY (invoice_id, organization_id)
        REFERENCES public.invoices (id, organization_id),
    CONSTRAINT invoice_payments_recorder_org_fkey
        FOREIGN KEY (recorded_by, organization_id)
        REFERENCES public.profiles (id, organization_id),
    CONSTRAINT invoice_payments_void_reason_check
        CHECK (status <> 'void' OR nullif(btrim(void_reason), '') IS NOT NULL)
);

CREATE INDEX invoice_payments_invoice_idx
    ON public.invoice_payments (organization_id, invoice_id);

CREATE OR REPLACE FUNCTION public.validate_invoice_payment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_direction text;
    v_doc_type text;
    v_status text;
    v_total numeric(12,2);
    v_existing numeric(12,2);
    v_credits numeric(12,2);
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF OLD.status = 'void' THEN
            RAISE EXCEPTION 'A voided payment cannot be changed.';
        END IF;
        IF NEW.status <> 'void'
           OR nullif(btrim(NEW.void_reason), '') IS NULL
           OR NEW.id IS DISTINCT FROM OLD.id
           OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
           OR NEW.invoice_id IS DISTINCT FROM OLD.invoice_id
           OR NEW.payment_type IS DISTINCT FROM OLD.payment_type
           OR NEW.amount IS DISTINCT FROM OLD.amount
           OR NEW.payment_date IS DISTINCT FROM OLD.payment_date
           OR NEW.payment_method IS DISTINCT FROM OLD.payment_method
           OR NEW.reference_number IS DISTINCT FROM OLD.reference_number
           OR NEW.recorded_by IS DISTINCT FROM OLD.recorded_by
        THEN
            RAISE EXCEPTION 'A recorded payment may only be voided with a reason.';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.status <> 'recorded' THEN
        RAISE EXCEPTION 'A payment must be recorded before it can be voided.';
    END IF;
    IF auth.uid() IS NOT NULL THEN
        NEW.recorded_by := auth.uid();
    END IF;

    SELECT direction, document_type, status, total_amount
    INTO v_direction, v_doc_type, v_status, v_total
    FROM public.invoices
    WHERE id = NEW.invoice_id
      AND organization_id = NEW.organization_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Invoice not found.';
    END IF;
    IF v_status NOT IN ('sent', 'partially_paid', 'paid', 'overdue') THEN
        RAISE EXCEPTION 'Payments can only be recorded against issued invoices.';
    END IF;
    IF v_doc_type <> 'invoice' THEN
        RAISE EXCEPTION 'Payments cannot be recorded directly against credit notes.';
    END IF;
    IF (v_direction = 'customer' AND NEW.payment_type <> 'received')
       OR (v_direction = 'vendor' AND NEW.payment_type <> 'paid') THEN
        RAISE EXCEPTION 'Payment type does not match invoice direction.';
    END IF;

    SELECT COALESCE(SUM(amount), 0)
    INTO v_existing
    FROM public.invoice_payments
    WHERE invoice_id = NEW.invoice_id
      AND organization_id = NEW.organization_id
      AND status = 'recorded';

    SELECT COALESCE(SUM(amount), 0)
    INTO v_credits
    FROM public.invoice_credit_applications
    WHERE invoice_id = NEW.invoice_id
      AND organization_id = NEW.organization_id
      AND status = 'applied';

    IF v_existing + v_credits + NEW.amount > v_total THEN
        RAISE EXCEPTION 'Payment exceeds the remaining invoice balance.';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER invoice_payments_validate
BEFORE INSERT OR UPDATE ON public.invoice_payments
FOR EACH ROW EXECUTE FUNCTION public.validate_invoice_payment();

CREATE OR REPLACE FUNCTION public.prevent_payment_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    RAISE EXCEPTION 'Payments cannot be deleted. Void the payment instead.';
END;
$$;

CREATE TRIGGER invoice_payments_no_delete
BEFORE DELETE ON public.invoice_payments
FOR EACH ROW EXECUTE FUNCTION public.prevent_payment_delete();

-- ------------------------------------------------------------
-- 7. Credit notes and applications
-- ------------------------------------------------------------
CREATE TABLE public.invoice_credit_applications (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL,
    credit_note_id uuid NOT NULL,
    invoice_id uuid NOT NULL,
    amount numeric(12,2) NOT NULL CHECK (amount > 0),
    status text NOT NULL DEFAULT 'applied'
        CHECK (status IN ('applied', 'void')),
    applied_at timestamptz NOT NULL DEFAULT now(),
    applied_by uuid DEFAULT auth.uid(),
    void_reason text,
    CONSTRAINT credit_application_note_org_fkey
        FOREIGN KEY (credit_note_id, organization_id)
        REFERENCES public.invoices (id, organization_id),
    CONSTRAINT credit_application_invoice_org_fkey
        FOREIGN KEY (invoice_id, organization_id)
        REFERENCES public.invoices (id, organization_id),
    CONSTRAINT credit_application_user_org_fkey
        FOREIGN KEY (applied_by, organization_id)
        REFERENCES public.profiles (id, organization_id),
    CONSTRAINT credit_application_not_self_check
        CHECK (credit_note_id <> invoice_id),
    CONSTRAINT credit_application_void_reason_check
        CHECK (status <> 'void' OR nullif(btrim(void_reason), '') IS NOT NULL)
);

CREATE INDEX invoice_credit_applications_invoice_idx
    ON public.invoice_credit_applications (organization_id, invoice_id);
CREATE INDEX invoice_credit_applications_note_idx
    ON public.invoice_credit_applications (organization_id, credit_note_id);

CREATE OR REPLACE FUNCTION public.validate_invoice_credit_application()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_note_total numeric(12,2);
    v_note_type text;
    v_note_direction text;
    v_note_status text;
    v_note_related_invoice uuid;
    v_invoice_total numeric(12,2);
    v_invoice_type text;
    v_invoice_direction text;
    v_invoice_status text;
    v_note_used numeric(12,2);
    v_invoice_paid numeric(12,2);
    v_invoice_credits numeric(12,2);
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF OLD.status = 'void' THEN
            RAISE EXCEPTION 'A voided credit application cannot be changed.';
        END IF;
        IF NEW.status <> 'void'
           OR nullif(btrim(NEW.void_reason), '') IS NULL
           OR NEW.id IS DISTINCT FROM OLD.id
           OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
           OR NEW.credit_note_id IS DISTINCT FROM OLD.credit_note_id
           OR NEW.invoice_id IS DISTINCT FROM OLD.invoice_id
           OR NEW.amount IS DISTINCT FROM OLD.amount
           OR NEW.applied_by IS DISTINCT FROM OLD.applied_by
        THEN
            RAISE EXCEPTION 'A credit application may only be voided with a reason.';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.status <> 'applied' THEN
        RAISE EXCEPTION 'A credit application must be applied before it can be voided.';
    END IF;
    IF auth.uid() IS NOT NULL THEN
        NEW.applied_by := auth.uid();
    END IF;

    -- Lock both documents in a stable order to reduce deadlock risk.
    PERFORM 1
    FROM public.invoices
    WHERE organization_id = NEW.organization_id
      AND id IN (NEW.credit_note_id, NEW.invoice_id)
    ORDER BY id
    FOR UPDATE;

    SELECT total_amount, document_type, direction, status, related_invoice_id
    INTO v_note_total, v_note_type, v_note_direction, v_note_status, v_note_related_invoice
    FROM public.invoices
    WHERE id = NEW.credit_note_id
      AND organization_id = NEW.organization_id;

    SELECT total_amount, document_type, direction, status
    INTO v_invoice_total, v_invoice_type, v_invoice_direction, v_invoice_status
    FROM public.invoices
    WHERE id = NEW.invoice_id
      AND organization_id = NEW.organization_id;

    IF v_note_type <> 'credit_note'
       OR v_note_direction <> 'customer'
       OR v_note_status <> 'sent' THEN
        RAISE EXCEPTION 'The selected credit note is not available.';
    END IF;

    IF v_note_related_invoice IS DISTINCT FROM NEW.invoice_id THEN
        RAISE EXCEPTION 'A credit note can only be applied to its referenced original invoice.';
    END IF;

    IF v_invoice_type <> 'invoice'
       OR v_invoice_direction <> 'customer'
       OR v_invoice_status NOT IN ('sent', 'partially_paid', 'paid', 'overdue') THEN
        RAISE EXCEPTION 'The selected invoice cannot receive this credit.';
    END IF;

    SELECT COALESCE(SUM(amount), 0)
    INTO v_note_used
    FROM public.invoice_credit_applications
    WHERE credit_note_id = NEW.credit_note_id
      AND organization_id = NEW.organization_id
      AND status = 'applied';

    SELECT COALESCE(SUM(amount), 0)
    INTO v_invoice_paid
    FROM public.invoice_payments
    WHERE invoice_id = NEW.invoice_id
      AND organization_id = NEW.organization_id
      AND status = 'recorded';

    SELECT COALESCE(SUM(amount), 0)
    INTO v_invoice_credits
    FROM public.invoice_credit_applications
    WHERE invoice_id = NEW.invoice_id
      AND organization_id = NEW.organization_id
      AND status = 'applied';

    IF v_note_used + NEW.amount > v_note_total THEN
        RAISE EXCEPTION 'Credit application exceeds the remaining credit note value.';
    END IF;

    IF v_invoice_paid + v_invoice_credits + NEW.amount > v_invoice_total THEN
        RAISE EXCEPTION 'Credit application exceeds the remaining invoice balance.';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER invoice_credit_applications_validate
BEFORE INSERT OR UPDATE ON public.invoice_credit_applications
FOR EACH ROW EXECUTE FUNCTION public.validate_invoice_credit_application();

CREATE OR REPLACE FUNCTION public.prevent_credit_application_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    RAISE EXCEPTION 'Credit applications cannot be deleted. Void the application instead.';
END;
$$;

CREATE TRIGGER invoice_credit_applications_no_delete
BEFORE DELETE ON public.invoice_credit_applications
FOR EACH ROW EXECUTE FUNCTION public.prevent_credit_application_delete();

-- ------------------------------------------------------------
-- 8. Balance view and payment/credit-driven status refresh
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW public.invoice_balances
WITH (security_invoker = true)
AS
SELECT
    balances.invoice_id,
    balances.organization_id,
    balances.direction,
    balances.document_type,
    balances.status,
    balances.total_amount,
    balances.amount_paid,
    balances.amount_credited,
    balances.balance_due,
    balances.due_date,
    (
        balances.due_date IS NOT NULL
        AND balances.due_date < CURRENT_DATE
        AND balances.balance_due > 0
    ) AS is_past_due
FROM (
    SELECT
        i.id AS invoice_id,
        i.organization_id,
        i.direction,
        i.document_type,
        i.status,
        i.total_amount,
        COALESCE(p.amount_paid, 0)::numeric(12,2) AS amount_paid,
        COALESCE(c.amount_credited, 0)::numeric(12,2) AS amount_credited,
        GREATEST(
            i.total_amount
            - COALESCE(p.amount_paid, 0)
            - CASE WHEN i.direction = 'customer'
                   THEN COALESCE(c.amount_credited, 0)
                   ELSE 0 END,
            0
        )::numeric(12,2) AS balance_due,
        i.due_date
    FROM public.invoices i
    LEFT JOIN (
        SELECT organization_id, invoice_id, SUM(amount) AS amount_paid
        FROM public.invoice_payments
        WHERE status = 'recorded'
        GROUP BY organization_id, invoice_id
    ) p ON p.organization_id = i.organization_id
       AND p.invoice_id = i.id
    LEFT JOIN (
        SELECT organization_id, invoice_id, SUM(amount) AS amount_credited
        FROM public.invoice_credit_applications
        WHERE status = 'applied'
        GROUP BY organization_id, invoice_id
    ) c ON c.organization_id = i.organization_id
       AND c.invoice_id = i.id
) balances;
CREATE OR REPLACE FUNCTION public.refresh_invoice_payment_status()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_invoice_id uuid;
    v_org_id uuid;
    v_total numeric(12,2);
    v_direction text;
    v_status text;
    v_due_date date;
    v_paid numeric(12,2);
    v_credits numeric(12,2);
    v_balance numeric(12,2);
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_invoice_id := OLD.invoice_id;
        v_org_id := OLD.organization_id;
    ELSE
        v_invoice_id := NEW.invoice_id;
        v_org_id := NEW.organization_id;
    END IF;

    SELECT total_amount, direction, status, due_date
    INTO v_total, v_direction, v_status, v_due_date
    FROM public.invoices
    WHERE id = v_invoice_id
      AND organization_id = v_org_id
    FOR UPDATE;

    IF NOT FOUND OR v_status IN ('draft', 'approved', 'void') THEN
        RETURN NULL;
    END IF;

    SELECT COALESCE(SUM(amount), 0)
    INTO v_paid
    FROM public.invoice_payments
    WHERE invoice_id = v_invoice_id
      AND organization_id = v_org_id
      AND status = 'recorded';

    SELECT COALESCE(SUM(amount), 0)
    INTO v_credits
    FROM public.invoice_credit_applications
    WHERE invoice_id = v_invoice_id
      AND organization_id = v_org_id
      AND status = 'applied';

    v_balance := v_total - v_paid
        - CASE WHEN v_direction = 'customer' THEN v_credits ELSE 0 END;

    UPDATE public.invoices
    SET status = CASE
        WHEN v_balance <= 0 AND v_total > 0 THEN 'paid'
        WHEN v_balance < v_total THEN 'partially_paid'
        WHEN v_due_date IS NOT NULL AND v_due_date < CURRENT_DATE THEN 'overdue'
        ELSE 'sent'
    END,
    updated_at = now()
    WHERE id = v_invoice_id
      AND organization_id = v_org_id
      AND status IS DISTINCT FROM CASE
        WHEN v_balance <= 0 AND v_total > 0 THEN 'paid'
        WHEN v_balance < v_total THEN 'partially_paid'
        WHEN v_due_date IS NOT NULL AND v_due_date < CURRENT_DATE THEN 'overdue'
        ELSE 'sent'
      END;

    RETURN NULL;
END;
$$;

CREATE TRIGGER invoice_payments_refresh_status
AFTER INSERT OR UPDATE ON public.invoice_payments
FOR EACH ROW EXECUTE FUNCTION public.refresh_invoice_payment_status();

CREATE TRIGGER invoice_credits_refresh_status
AFTER INSERT OR UPDATE ON public.invoice_credit_applications
FOR EACH ROW EXECUTE FUNCTION public.refresh_invoice_payment_status();

-- Validate invoice issue/status transitions and prevent voiding documents
-- while active payments or credit applications remain.
CREATE OR REPLACE FUNCTION public.validate_invoice_status()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
    v_item_count bigint;
    v_subtotal numeric(12,2);
    v_tax numeric(12,2);
    v_paid numeric(12,2);
    v_credits numeric(12,2);
    v_balance numeric(12,2);
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.status <> 'draft' THEN
            RAISE EXCEPTION 'Invoices must be created as drafts.';
        END IF;
        RETURN NEW;
    END IF;

    IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
        RETURN NEW;
    END IF;

    IF NOT (
        (OLD.status = 'draft' AND NEW.status IN ('approved', 'sent', 'void'))
        OR (OLD.status = 'approved' AND NEW.status IN ('sent', 'void'))
        OR (OLD.status IN ('sent', 'partially_paid', 'paid', 'overdue')
            AND NEW.status IN ('sent', 'partially_paid', 'paid', 'overdue', 'void'))
    ) THEN
        RAISE EXCEPTION 'This invoice status transition is not allowed.';
    END IF;

    IF NEW.status IN ('approved', 'sent') THEN
        SELECT count(*),
               COALESCE(sum(line_subtotal), 0)::numeric(12,2),
               COALESCE(sum(tax_amount), 0)::numeric(12,2)
        INTO v_item_count, v_subtotal, v_tax
        FROM public.invoice_items
        WHERE invoice_id = NEW.id
          AND organization_id = NEW.organization_id;

        IF v_item_count = 0 OR v_subtotal + v_tax <= 0 THEN
            RAISE EXCEPTION 'An invoice must contain at least one non-zero line item before approval or sending.';
        END IF;

        IF NEW.subtotal IS DISTINCT FROM v_subtotal
           OR NEW.tax_total IS DISTINCT FROM v_tax
           OR NEW.total_amount IS DISTINCT FROM v_subtotal + v_tax THEN
            RAISE EXCEPTION 'Invoice totals do not match the saved line items.';
        END IF;
    END IF;

    IF NEW.status = 'approved' AND OLD.status <> 'approved' THEN
        NEW.approved_by := auth.uid();
        NEW.approved_at := now();
    ELSIF NEW.status = 'sent' AND OLD.status IN ('draft', 'approved') THEN
        NEW.sent_at := now();
    END IF;

    IF NEW.status = 'void' THEN
        IF EXISTS (
            SELECT 1 FROM public.invoice_payments
            WHERE invoice_id = NEW.id AND organization_id = NEW.organization_id
              AND status = 'recorded'
        ) OR EXISTS (
            SELECT 1 FROM public.invoice_credit_applications
            WHERE organization_id = NEW.organization_id
              AND status = 'applied'
              AND (invoice_id = NEW.id OR credit_note_id = NEW.id)
        ) OR EXISTS (
            SELECT 1 FROM public.invoices cn
            WHERE cn.organization_id = NEW.organization_id
              AND cn.related_invoice_id = NEW.id
              AND cn.document_type = 'credit_note'
              AND cn.status <> 'void'
        ) THEN
            RAISE EXCEPTION 'Void active payments, credit applications, and related credit notes before voiding this invoice.';
        END IF;
        NEW.voided_at := COALESCE(NEW.voided_at, now());
        RETURN NEW;
    END IF;

    IF NEW.status IN ('sent', 'partially_paid', 'paid', 'overdue') THEN
        SELECT COALESCE(sum(amount), 0) INTO v_paid
        FROM public.invoice_payments
        WHERE invoice_id = NEW.id AND organization_id = NEW.organization_id
          AND status = 'recorded';

        SELECT COALESCE(sum(amount), 0) INTO v_credits
        FROM public.invoice_credit_applications
        WHERE invoice_id = NEW.id AND organization_id = NEW.organization_id
          AND status = 'applied';

        v_balance := NEW.total_amount - v_paid
            - CASE WHEN NEW.direction = 'customer' THEN v_credits ELSE 0 END;

        IF NEW.status = 'paid' AND (NEW.total_amount <= 0 OR v_balance > 0) THEN
            RAISE EXCEPTION 'An invoice cannot be marked paid while a balance remains.';
        ELSIF NEW.status = 'partially_paid'
              AND NOT (v_balance > 0 AND v_balance < NEW.total_amount) THEN
            RAISE EXCEPTION 'Partially paid status does not match the recorded balance.';
        ELSIF NEW.status = 'overdue'
              AND (v_balance <= 0 OR NEW.due_date IS NULL OR NEW.due_date >= CURRENT_DATE) THEN
            RAISE EXCEPTION 'Overdue status does not match the due date and balance.';
        ELSIF NEW.status = 'sent'
              AND (v_balance < NEW.total_amount OR
                   (NEW.due_date IS NOT NULL AND NEW.due_date < CURRENT_DATE)) THEN
            RAISE EXCEPTION 'Sent status does not match the due date or recorded payments.';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER invoices_validate_status
BEFORE INSERT OR UPDATE OF status ON public.invoices
FOR EACH ROW EXECUTE FUNCTION public.validate_invoice_status();

-- ------------------------------------------------------------
-- 9. Invoice activity and attachments metadata
-- ------------------------------------------------------------
CREATE TABLE public.invoice_activity (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL,
    invoice_id uuid NOT NULL,
    activity_type text NOT NULL CHECK (activity_type IN (
        'created', 'edited', 'approved', 'sent', 'voided',
        'payment_recorded', 'payment_voided',
        'credit_applied', 'credit_voided',
        'attachment_added', 'attachment_removed'
    )),
    description text,
    performed_by uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT invoice_activity_invoice_org_fkey
        FOREIGN KEY (invoice_id, organization_id)
        REFERENCES public.invoices (id, organization_id),
    CONSTRAINT invoice_activity_user_org_fkey
        FOREIGN KEY (performed_by, organization_id)
        REFERENCES public.profiles (id, organization_id)
);

CREATE INDEX invoice_activity_invoice_idx
    ON public.invoice_activity (organization_id, invoice_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.prevent_invoice_activity_changes()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    RAISE EXCEPTION 'Invoice activity history cannot be edited or deleted.';
END;
$$;

CREATE TRIGGER invoice_activity_immutable
BEFORE UPDATE OR DELETE ON public.invoice_activity
FOR EACH ROW EXECUTE FUNCTION public.prevent_invoice_activity_changes();

CREATE TABLE public.invoice_attachments (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL,
    invoice_id uuid NOT NULL,
    file_name text NOT NULL,
    storage_path text NOT NULL,
    content_type text,
    file_size bigint CHECK (file_size IS NULL OR file_size >= 0),
    uploaded_by uuid DEFAULT auth.uid(),
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT invoice_attachment_invoice_org_fkey
        FOREIGN KEY (invoice_id, organization_id)
        REFERENCES public.invoices (id, organization_id),
    CONSTRAINT invoice_attachment_user_org_fkey
        FOREIGN KEY (uploaded_by, organization_id)
        REFERENCES public.profiles (id, organization_id),
    CONSTRAINT invoice_attachment_path_unique UNIQUE (storage_path)
);

CREATE INDEX invoice_attachments_invoice_idx
    ON public.invoice_attachments (organization_id, invoice_id);

-- Ensure attachment metadata paths are scoped to the same organization
-- and invoice, with exactly one filename segment.
CREATE OR REPLACE FUNCTION public.validate_invoice_attachment_path()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    IF auth.uid() IS NOT NULL THEN
        NEW.uploaded_by := auth.uid();
    END IF;

    IF array_length(string_to_array(NEW.storage_path, '/'), 1) <> 3
       OR split_part(NEW.storage_path, '/', 1) <> NEW.organization_id::text
       OR split_part(NEW.storage_path, '/', 2) <> NEW.invoice_id::text
       OR nullif(split_part(NEW.storage_path, '/', 3), '') IS NULL THEN
        RAISE EXCEPTION 'Attachment storage path must be organization_id/invoice_id/filename.';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER invoice_attachments_validate_path
BEFORE INSERT
ON public.invoice_attachments
FOR EACH ROW EXECUTE FUNCTION public.validate_invoice_attachment_path();

-- Attachment metadata is immutable after upload. Remove and re-upload
-- an attachment when a file or its metadata needs to be replaced.
CREATE OR REPLACE FUNCTION public.prevent_invoice_attachment_update()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    RAISE EXCEPTION
        'Attachment metadata cannot be changed. Remove the attachment and upload it again.';
END;
$$;

CREATE TRIGGER invoice_attachments_immutable
BEFORE UPDATE ON public.invoice_attachments
FOR EACH ROW EXECUTE FUNCTION public.prevent_invoice_attachment_update();

-- Automatic, append-only audit events for invoices, payments, credits,
-- and attachment metadata. SECURITY DEFINER permits safe trigger inserts
-- without granting clients direct activity-table write access.
CREATE OR REPLACE FUNCTION public.log_invoice_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_invoice_id uuid;
    v_org_id uuid;
    v_type text;
    v_description text;
    v_actor uuid;
BEGIN
    IF TG_TABLE_NAME = 'invoices' THEN
        v_invoice_id := NEW.id;
        v_org_id := NEW.organization_id;
        v_actor := COALESCE(NEW.created_by, auth.uid());
        IF TG_OP = 'INSERT' THEN
            v_type := 'created';
            v_description := 'Invoice draft created.';
        ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
            v_type := CASE NEW.status
                WHEN 'approved' THEN 'approved'
                WHEN 'sent' THEN 'sent'
                WHEN 'void' THEN 'voided'
                ELSE 'edited'
            END;
            v_description := 'Invoice status changed to ' || NEW.status || '.';
            v_actor := auth.uid();
        ELSE
            v_type := 'edited';
            v_description := 'Invoice details updated.';
            v_actor := auth.uid();
        END IF;
    ELSIF TG_TABLE_NAME = 'invoice_payments' THEN
        v_invoice_id := NEW.invoice_id;
        v_org_id := NEW.organization_id;
        v_actor := COALESCE(NEW.recorded_by, auth.uid());
        IF TG_OP = 'UPDATE' AND NEW.status = 'void' THEN
            v_type := 'payment_voided';
            v_description := 'Payment voided: ' || NEW.void_reason;
        ELSE
            v_type := 'payment_recorded';
            v_description := 'Payment of ' || NEW.amount::text || ' recorded.';
        END IF;
    ELSIF TG_TABLE_NAME = 'invoice_credit_applications' THEN
        v_invoice_id := NEW.invoice_id;
        v_org_id := NEW.organization_id;
        v_actor := COALESCE(NEW.applied_by, auth.uid());
        IF TG_OP = 'UPDATE' AND NEW.status = 'void' THEN
            v_type := 'credit_voided';
            v_description := 'Credit application voided: ' || NEW.void_reason;
        ELSE
            v_type := 'credit_applied';
            v_description := 'Credit of ' || NEW.amount::text || ' applied.';
        END IF;
    ELSIF TG_TABLE_NAME = 'invoice_attachments' THEN
        IF TG_OP = 'DELETE' THEN
            v_invoice_id := OLD.invoice_id;
            v_org_id := OLD.organization_id;
            v_actor := auth.uid();
            v_type := 'attachment_removed';
            v_description := 'Attachment removed: ' || OLD.file_name;
        ELSE
            v_invoice_id := NEW.invoice_id;
            v_org_id := NEW.organization_id;
            v_actor := COALESCE(NEW.uploaded_by, auth.uid());
            v_type := 'attachment_added';
            v_description := 'Attachment added: ' || NEW.file_name;
        END IF;
    END IF;

    INSERT INTO public.invoice_activity (
        organization_id, invoice_id, activity_type, description, performed_by
    ) VALUES (v_org_id, v_invoice_id, v_type, v_description, v_actor);

    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER invoices_activity_log
AFTER INSERT OR UPDATE ON public.invoices
FOR EACH ROW EXECUTE FUNCTION public.log_invoice_activity();

CREATE TRIGGER invoice_payments_activity_log
AFTER INSERT OR UPDATE ON public.invoice_payments
FOR EACH ROW EXECUTE FUNCTION public.log_invoice_activity();

CREATE TRIGGER invoice_credits_activity_log
AFTER INSERT OR UPDATE ON public.invoice_credit_applications
FOR EACH ROW EXECUTE FUNCTION public.log_invoice_activity();

CREATE TRIGGER invoice_attachments_activity_log
AFTER INSERT OR DELETE ON public.invoice_attachments
FOR EACH ROW EXECUTE FUNCTION public.log_invoice_activity();

-- ------------------------------------------------------------
-- 10. Recurring invoice templates and runs
-- ------------------------------------------------------------
CREATE TABLE public.recurring_invoice_templates (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL
        REFERENCES public.organizations(id) ON DELETE RESTRICT,
    property_id uuid NOT NULL,
    client_profile_id uuid,
    billing_name text NOT NULL CHECK (nullif(btrim(billing_name), '') IS NOT NULL),
    billing_email text,
    billing_phone text,
    billing_address text,
    frequency text NOT NULL
        CHECK (frequency IN ('weekly', 'monthly', 'quarterly', 'annually')),
    start_date date NOT NULL,
    end_date date,
    next_invoice_date date NOT NULL,
    -- Preserve the intended day (e.g. the 31st) across short months.
    schedule_anchor_day smallint NOT NULL DEFAULT 1
        CHECK (schedule_anchor_day BETWEEN 1 AND 31),
    active boolean NOT NULL DEFAULT true,
    notes text,
    created_by uuid DEFAULT auth.uid(),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT recurring_templates_id_org_unique UNIQUE (id, organization_id),
    CONSTRAINT recurring_template_property_org_fkey
        FOREIGN KEY (property_id, organization_id)
        REFERENCES public.properties (id, organization_id),
    CONSTRAINT recurring_template_client_org_fkey
        FOREIGN KEY (client_profile_id, organization_id)
        REFERENCES public.profiles (id, organization_id),
    CONSTRAINT recurring_template_creator_org_fkey
        FOREIGN KEY (created_by, organization_id)
        REFERENCES public.profiles (id, organization_id),
    CONSTRAINT recurring_template_dates_check
        CHECK (end_date IS NULL OR end_date >= start_date),
    CONSTRAINT recurring_template_next_date_check
        CHECK (next_invoice_date >= start_date)
);

CREATE INDEX recurring_templates_due_idx
    ON public.recurring_invoice_templates (organization_id, active, next_invoice_date);

CREATE TABLE public.recurring_invoice_template_items (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL,
    template_id uuid NOT NULL,
    description text NOT NULL,
    quantity numeric(12,3) NOT NULL DEFAULT 1 CHECK (quantity > 0),
    unit_price numeric(12,2) NOT NULL DEFAULT 0 CHECK (unit_price >= 0),
    tax_rate numeric(7,4) NOT NULL DEFAULT 0 CHECK (tax_rate >= 0 AND tax_rate <= 100),
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT recurring_template_items_org_fkey
        FOREIGN KEY (template_id, organization_id)
        REFERENCES public.recurring_invoice_templates (id, organization_id)
        ON DELETE RESTRICT
);

CREATE INDEX recurring_template_items_template_idx
    ON public.recurring_invoice_template_items (organization_id, template_id);

CREATE OR REPLACE FUNCTION public.validate_recurring_invoice_template()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.schedule_anchor_day := EXTRACT(DAY FROM NEW.start_date)::smallint;
        IF auth.uid() IS NOT NULL THEN
            NEW.created_by := auth.uid();
        END IF;
    ELSIF NEW.start_date IS DISTINCT FROM OLD.start_date THEN
        NEW.schedule_anchor_day := EXTRACT(DAY FROM NEW.start_date)::smallint;
    END IF;

    IF NEW.client_profile_id IS NOT NULL AND NOT EXISTS (
        SELECT 1
        FROM public.client_properties cp
        WHERE cp.organization_id = NEW.organization_id
          AND cp.profile_id = NEW.client_profile_id
          AND cp.property_id = NEW.property_id
    ) THEN
        RAISE EXCEPTION 'The selected recurring-invoice client is not assigned to this property.';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER recurring_templates_validate_client
BEFORE INSERT OR UPDATE OF organization_id, property_id, client_profile_id, start_date
ON public.recurring_invoice_templates
FOR EACH ROW EXECUTE FUNCTION public.validate_recurring_invoice_template();

CREATE TABLE public.recurring_invoice_runs (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL,
    template_id uuid NOT NULL,
    scheduled_date date NOT NULL,
    invoice_id uuid,
    status text NOT NULL DEFAULT 'pending'
        CHECK (status IN ('pending', 'generated', 'failed')),
    error_message text,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT recurring_run_template_org_fkey
        FOREIGN KEY (template_id, organization_id)
        REFERENCES public.recurring_invoice_templates (id, organization_id),
    CONSTRAINT recurring_run_invoice_org_fkey
        FOREIGN KEY (invoice_id, organization_id)
        REFERENCES public.invoices (id, organization_id),
    CONSTRAINT recurring_run_unique_date
        UNIQUE (organization_id, template_id, scheduled_date)
);

CREATE INDEX recurring_invoice_runs_template_idx
    ON public.recurring_invoice_runs (organization_id, template_id, scheduled_date DESC);

-- Generate one draft invoice for a scheduled occurrence.
-- This function is administrator-only and is intended for an
-- authenticated admin action initially; scheduled automation can
-- be added later through a trusted server-side service.
CREATE OR REPLACE FUNCTION public.generate_recurring_invoice_draft(
    p_template_id uuid,
    p_scheduled_date date
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_org_id uuid;
    v_property_id uuid;
    v_client_id uuid;
    v_billing_name text;
    v_billing_email text;
    v_billing_phone text;
    v_billing_address text;
    v_invoice_id uuid;
    v_run_id uuid;
    v_run_status text;
    v_uid uuid;
    v_next_date date;
BEGIN
    v_uid := auth.uid();

    IF v_uid IS NULL OR NOT EXISTS (
        SELECT 1
        FROM public.profiles p
        WHERE p.id = v_uid
          AND p.role = 'Admin'
    ) THEN
        RAISE EXCEPTION 'Only an organization administrator may generate recurring invoices.';
    END IF;

    -- Lock the template first and verify that the caller is an
    -- administrator in the template's organization.
    SELECT t.organization_id
    INTO v_org_id
    FROM public.recurring_invoice_templates t
    JOIN public.profiles p
      ON p.organization_id = t.organization_id
     AND p.id = v_uid
     AND p.role = 'Admin'
    WHERE t.id = p_template_id
    FOR UPDATE OF t;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active recurring template not found or scheduled date does not match its next invoice date.';
    END IF;

    -- Return an existing generated invoice before checking the
    -- template's next date. This makes retries idempotent.
    SELECT r.invoice_id, r.status
    INTO v_invoice_id, v_run_status
    FROM public.recurring_invoice_runs r
    WHERE r.organization_id = v_org_id
      AND r.template_id = p_template_id
      AND r.scheduled_date = p_scheduled_date;

    IF FOUND THEN
        IF v_run_status = 'generated' AND v_invoice_id IS NOT NULL THEN
            RETURN v_invoice_id;
        END IF;

        RAISE EXCEPTION 'This recurring invoice occurrence already has a run record that is not fully generated.';
    END IF;

    -- No prior run exists. Confirm that this is the next eligible
    -- occurrence and load the billing snapshot.
    SELECT t.property_id, t.client_profile_id,
           t.billing_name, t.billing_email, t.billing_phone, t.billing_address
    INTO v_property_id, v_client_id,
         v_billing_name, v_billing_email, v_billing_phone, v_billing_address
    FROM public.recurring_invoice_templates t
    WHERE t.id = p_template_id
      AND t.organization_id = v_org_id
      AND t.active = true
      AND t.next_invoice_date = p_scheduled_date
      AND (t.end_date IS NULL OR p_scheduled_date <= t.end_date);

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active recurring template not found or scheduled date does not match its next invoice date.';
    END IF;

    INSERT INTO public.recurring_invoice_runs (
        organization_id, template_id, scheduled_date, status
    )
    VALUES (v_org_id, p_template_id, p_scheduled_date, 'pending')
    ON CONFLICT (organization_id, template_id, scheduled_date)
    DO NOTHING
    RETURNING id INTO v_run_id;

    IF v_run_id IS NULL THEN
        SELECT invoice_id, status
        INTO v_invoice_id, v_run_status
        FROM public.recurring_invoice_runs
        WHERE organization_id = v_org_id
          AND template_id = p_template_id
          AND scheduled_date = p_scheduled_date;

        IF v_run_status = 'generated' AND v_invoice_id IS NOT NULL THEN
            RETURN v_invoice_id;
        END IF;

        RAISE EXCEPTION 'This recurring invoice occurrence already has a run record.';
    END IF;

    INSERT INTO public.invoices (
        organization_id, direction, document_type, source, status,
        property_id, client_profile_id,
        billing_name, billing_email, billing_phone, billing_address,
        invoice_date, created_by, notes
    )
    VALUES (
        v_org_id, 'customer', 'invoice', 'recurring', 'draft',
        v_property_id, v_client_id,
        v_billing_name, v_billing_email, v_billing_phone, v_billing_address,
        p_scheduled_date, v_uid, 'Generated from recurring invoice template.'
    )
    RETURNING id INTO v_invoice_id;

    INSERT INTO public.invoice_items (
        organization_id, invoice_id, description, quantity, unit_price, tax_rate
    )
    SELECT
        v_org_id, v_invoice_id, description, quantity, unit_price, tax_rate
    FROM public.recurring_invoice_template_items
    WHERE organization_id = v_org_id
      AND template_id = p_template_id;

    IF NOT EXISTS (
        SELECT 1 FROM public.invoice_items
        WHERE organization_id = v_org_id
          AND invoice_id = v_invoice_id
    ) THEN
        RAISE EXCEPTION 'Recurring invoice template has no line items.';
    END IF;

    UPDATE public.recurring_invoice_runs
    SET invoice_id = v_invoice_id,
        status = 'generated'
    WHERE id = v_run_id;

    -- Calculate the next occurrence separately from the UPDATE. This avoids
    -- relying on a LATERAL reference to the UPDATE target row and keeps the
    -- date calculation straightforward for PostgreSQL to validate.
    SELECT CASE t.frequency
        WHEN 'weekly' THEN t.next_invoice_date + 7
        WHEN 'monthly' THEN (
            date_trunc('month', t.next_invoice_date)
            + interval '1 month'
            + (LEAST(
                t.schedule_anchor_day,
                EXTRACT(DAY FROM (
                    date_trunc('month', t.next_invoice_date) + interval '2 months - 1 day'
                ))::integer
            ) - 1) * interval '1 day'
        )::date
        WHEN 'quarterly' THEN (
            date_trunc('month', t.next_invoice_date)
            + interval '3 months'
            + (LEAST(
                t.schedule_anchor_day,
                EXTRACT(DAY FROM (
                    date_trunc('month', t.next_invoice_date) + interval '4 months - 1 day'
                ))::integer
            ) - 1) * interval '1 day'
        )::date
        WHEN 'annually' THEN (
            date_trunc('month', t.next_invoice_date)
            + interval '1 year'
            + (LEAST(
                t.schedule_anchor_day,
                EXTRACT(DAY FROM (
                    date_trunc('month', t.next_invoice_date) + interval '1 year 1 month - 1 day'
                ))::integer
            ) - 1) * interval '1 day'
        )::date
    END
    INTO v_next_date
    FROM public.recurring_invoice_templates t
    WHERE t.id = p_template_id
      AND t.organization_id = v_org_id;

    IF v_next_date IS NULL THEN
        RAISE EXCEPTION 'Unable to calculate the next recurring invoice date.';
    END IF;

    UPDATE public.recurring_invoice_templates t
    SET next_invoice_date = v_next_date,
        active = CASE
            WHEN t.end_date IS NOT NULL AND v_next_date > t.end_date
            THEN false
            ELSE true
        END,
        updated_at = now()
    WHERE t.id = p_template_id
      AND t.organization_id = v_org_id;

    -- invoices_activity_log records the creation event automatically.

    RETURN v_invoice_id;
END;
$$;

-- ------------------------------------------------------------
-- 11. Security helper functions
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.invoice_is_org_admin(p_org_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.profiles p
        WHERE p.id = auth.uid()
          AND p.organization_id = p_org_id
          AND p.role = 'Admin'
    );
$$;

CREATE OR REPLACE FUNCTION public.invoice_client_can_view(
    p_invoice_id uuid,
    p_org_id uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.invoices i
        JOIN public.profiles me
          ON me.id = auth.uid()
         AND me.organization_id = i.organization_id
         AND me.role = 'Client'
        JOIN public.client_properties cp
          ON cp.profile_id = me.id
         AND cp.organization_id = i.organization_id
         AND cp.property_id = i.property_id
        WHERE i.id = p_invoice_id
          AND i.organization_id = p_org_id
          AND i.direction = 'customer'
          AND i.client_profile_id = auth.uid()
          AND i.status IN ('sent', 'partially_paid', 'paid', 'overdue')
    );
$$;

-- ------------------------------------------------------------
-- 12. Enable RLS on all invoice tables
-- ------------------------------------------------------------
ALTER TABLE public.invoice_number_counters ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_credit_applications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_activity ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recurring_invoice_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recurring_invoice_template_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recurring_invoice_runs ENABLE ROW LEVEL SECURITY;

-- Counters: admins may read; writes are performed by the definer trigger.
CREATE POLICY invoice_counters_admin_select
ON public.invoice_number_counters
FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));

-- Invoices: admin select/insert/update, deliberately no delete policy.
CREATE POLICY invoices_admin_select
ON public.invoices
FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));

CREATE POLICY invoices_admin_insert
ON public.invoices
FOR INSERT TO authenticated
WITH CHECK (public.invoice_is_org_admin(organization_id));

CREATE POLICY invoices_admin_update
ON public.invoices
FOR UPDATE TO authenticated
USING (public.invoice_is_org_admin(organization_id))
WITH CHECK (public.invoice_is_org_admin(organization_id));

-- Client sees only issued customer invoices for assigned properties.
CREATE POLICY invoices_client_select
ON public.invoices
FOR SELECT TO authenticated
USING (public.invoice_client_can_view(id, organization_id));

-- Invoice items: admins manage; clients read items of visible invoices.
CREATE POLICY invoice_items_admin_select
ON public.invoice_items FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_items_admin_insert
ON public.invoice_items FOR INSERT TO authenticated
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_items_admin_update
ON public.invoice_items FOR UPDATE TO authenticated
USING (public.invoice_is_org_admin(organization_id))
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_items_admin_delete_draft_only
ON public.invoice_items FOR DELETE TO authenticated
USING (
    public.invoice_is_org_admin(organization_id)
    AND EXISTS (
        SELECT 1 FROM public.invoices i
        WHERE i.id = invoice_items.invoice_id
          AND i.organization_id = invoice_items.organization_id
          AND i.status = 'draft'
    )
);
CREATE POLICY invoice_items_client_select
ON public.invoice_items FOR SELECT TO authenticated
USING (public.invoice_client_can_view(invoice_id, organization_id));

-- Payments: admins manage by insert/update; no delete policy.
-- Clients may read payment history for their visible invoices.
CREATE POLICY invoice_payments_admin_select
ON public.invoice_payments FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_payments_admin_insert
ON public.invoice_payments FOR INSERT TO authenticated
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_payments_admin_update
ON public.invoice_payments FOR UPDATE TO authenticated
USING (public.invoice_is_org_admin(organization_id))
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_payments_client_select
ON public.invoice_payments FOR SELECT TO authenticated
USING (public.invoice_client_can_view(invoice_id, organization_id));

-- Credit applications: administrator-only.
CREATE POLICY invoice_credits_admin_select
ON public.invoice_credit_applications FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_credits_admin_insert
ON public.invoice_credit_applications FOR INSERT TO authenticated
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_credits_admin_update
ON public.invoice_credit_applications FOR UPDATE TO authenticated
USING (public.invoice_is_org_admin(organization_id))
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_credits_client_select
ON public.invoice_credit_applications FOR SELECT TO authenticated
USING (public.invoice_client_can_view(invoice_id, organization_id));

-- Activity: administrators can read; trigger functions append immutable entries.
CREATE POLICY invoice_activity_admin_select
ON public.invoice_activity FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));
-- Attachments: admins manage metadata; clients can read metadata
-- only when the parent invoice is visible.
CREATE POLICY invoice_attachments_admin_select
ON public.invoice_attachments FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_attachments_admin_insert
ON public.invoice_attachments FOR INSERT TO authenticated
WITH CHECK (public.invoice_is_org_admin(organization_id));

CREATE POLICY invoice_attachments_admin_delete
ON public.invoice_attachments FOR DELETE TO authenticated
USING (public.invoice_is_org_admin(organization_id));
CREATE POLICY invoice_attachments_client_select
ON public.invoice_attachments FOR SELECT TO authenticated
USING (public.invoice_client_can_view(invoice_id, organization_id));

-- Recurring templates and their children: administrator-only.
CREATE POLICY recurring_templates_admin_select
ON public.recurring_invoice_templates FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));
CREATE POLICY recurring_templates_admin_insert
ON public.recurring_invoice_templates FOR INSERT TO authenticated
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY recurring_templates_admin_update
ON public.recurring_invoice_templates FOR UPDATE TO authenticated
USING (public.invoice_is_org_admin(organization_id))
WITH CHECK (public.invoice_is_org_admin(organization_id));

CREATE POLICY recurring_template_items_admin_select
ON public.recurring_invoice_template_items FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));
CREATE POLICY recurring_template_items_admin_insert
ON public.recurring_invoice_template_items FOR INSERT TO authenticated
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY recurring_template_items_admin_update
ON public.recurring_invoice_template_items FOR UPDATE TO authenticated
USING (public.invoice_is_org_admin(organization_id))
WITH CHECK (public.invoice_is_org_admin(organization_id));
CREATE POLICY recurring_template_items_admin_delete
ON public.recurring_invoice_template_items FOR DELETE TO authenticated
USING (public.invoice_is_org_admin(organization_id));

CREATE POLICY recurring_runs_admin_select
ON public.recurring_invoice_runs FOR SELECT TO authenticated
USING (public.invoice_is_org_admin(organization_id));


-- ------------------------------------------------------------
-- 13. Private Supabase Storage bucket and policies
-- ------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public)
VALUES ('invoice-attachments', 'invoice-attachments', false)
ON CONFLICT (id) DO UPDATE SET public = false;

-- Remove only this migration's named policies if the migration is
-- being tested again in a rolled-back development database.
DROP POLICY IF EXISTS invoice_storage_admin_select ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_client_select ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_admin_insert ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_admin_update ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_admin_delete ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_invoice_bucket_guard ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_invoice_bucket_select_guard ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_invoice_bucket_insert_guard ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_invoice_bucket_update_guard ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_invoice_bucket_delete_guard ON storage.objects;
DROP POLICY IF EXISTS invoice_storage_invoice_bucket_anon_guard ON storage.objects;

-- Paths must be: organization_uuid/invoice_uuid/filename
CREATE POLICY invoice_storage_admin_select
ON storage.objects FOR SELECT TO authenticated
USING (
    bucket_id = 'invoice-attachments'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
    AND EXISTS (
        SELECT 1
        FROM public.invoices i
        WHERE i.organization_id::text = split_part(name, '/', 1)
          AND i.id::text = split_part(name, '/', 2)
          AND public.invoice_is_org_admin(i.organization_id)
    )
);

CREATE POLICY invoice_storage_client_select
ON storage.objects FOR SELECT TO authenticated
USING (
    bucket_id = 'invoice-attachments'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
    AND EXISTS (
        SELECT 1
        FROM public.invoices i
        WHERE i.organization_id::text = split_part(name, '/', 1)
          AND i.id::text = split_part(name, '/', 2)
          AND public.invoice_client_can_view(i.id, i.organization_id)
    )
);

CREATE POLICY invoice_storage_admin_insert
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
    bucket_id = 'invoice-attachments'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
    AND EXISTS (
        SELECT 1
        FROM public.invoices i
        WHERE i.organization_id::text = split_part(name, '/', 1)
          AND i.id::text = split_part(name, '/', 2)
          AND public.invoice_is_org_admin(i.organization_id)
    )
);

CREATE POLICY invoice_storage_admin_update
ON storage.objects FOR UPDATE TO authenticated
USING (
    bucket_id = 'invoice-attachments'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
    AND EXISTS (
        SELECT 1
        FROM public.invoices i
        WHERE i.organization_id::text = split_part(name, '/', 1)
          AND i.id::text = split_part(name, '/', 2)
          AND public.invoice_is_org_admin(i.organization_id)
    )
)
WITH CHECK (
    bucket_id = 'invoice-attachments'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
    AND EXISTS (
        SELECT 1
        FROM public.invoices i
        WHERE i.organization_id::text = split_part(name, '/', 1)
          AND i.id::text = split_part(name, '/', 2)
          AND public.invoice_is_org_admin(i.organization_id)
    )
);

CREATE POLICY invoice_storage_admin_delete
ON storage.objects FOR DELETE TO authenticated
USING (
    bucket_id = 'invoice-attachments'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
    AND EXISTS (
        SELECT 1
        FROM public.invoices i
        WHERE i.organization_id::text = split_part(name, '/', 1)
          AND i.id::text = split_part(name, '/', 2)
          AND public.invoice_is_org_admin(i.organization_id)
    )
);

-- Restrictive guards: PostgreSQL combines permissive policies with OR.
-- These operation-specific policies prevent broader Storage policies
-- from granting unauthorized access to the invoice bucket.

CREATE POLICY invoice_storage_invoice_bucket_select_guard
ON storage.objects AS RESTRICTIVE
FOR SELECT TO authenticated
USING (
    bucket_id <> 'invoice-attachments'
    OR (
        name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
        AND EXISTS (
            SELECT 1
            FROM public.invoices i
            WHERE i.organization_id::text = split_part(name, '/', 1)
              AND i.id::text = split_part(name, '/', 2)
              AND (
                  public.invoice_is_org_admin(i.organization_id)
                  OR public.invoice_client_can_view(i.id, i.organization_id)
              )
        )
    )
);

CREATE POLICY invoice_storage_invoice_bucket_insert_guard
ON storage.objects AS RESTRICTIVE
FOR INSERT TO authenticated
WITH CHECK (
    bucket_id <> 'invoice-attachments'
    OR (
        name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
        AND EXISTS (
            SELECT 1
            FROM public.invoices i
            WHERE i.organization_id::text = split_part(name, '/', 1)
              AND i.id::text = split_part(name, '/', 2)
              AND public.invoice_is_org_admin(i.organization_id)
        )
    )
);

CREATE POLICY invoice_storage_invoice_bucket_update_guard
ON storage.objects AS RESTRICTIVE
FOR UPDATE TO authenticated
USING (
    bucket_id <> 'invoice-attachments'
    OR (
        name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
        AND EXISTS (
            SELECT 1
            FROM public.invoices i
            WHERE i.organization_id::text = split_part(name, '/', 1)
              AND i.id::text = split_part(name, '/', 2)
              AND public.invoice_is_org_admin(i.organization_id)
        )
    )
)
WITH CHECK (
    bucket_id <> 'invoice-attachments'
    OR (
        name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
        AND EXISTS (
            SELECT 1
            FROM public.invoices i
            WHERE i.organization_id::text = split_part(name, '/', 1)
              AND i.id::text = split_part(name, '/', 2)
              AND public.invoice_is_org_admin(i.organization_id)
        )
    )
);

CREATE POLICY invoice_storage_invoice_bucket_delete_guard
ON storage.objects AS RESTRICTIVE
FOR DELETE TO authenticated
USING (
    bucket_id <> 'invoice-attachments'
    OR (
        name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$'
        AND EXISTS (
            SELECT 1
            FROM public.invoices i
            WHERE i.organization_id::text = split_part(name, '/', 1)
              AND i.id::text = split_part(name, '/', 2)
              AND public.invoice_is_org_admin(i.organization_id)
        )
    )
);

-- Anonymous users must never access this private invoice bucket,
-- regardless of any other permissive Storage policies.
CREATE POLICY invoice_storage_invoice_bucket_anon_guard
ON storage.objects AS RESTRICTIVE
FOR ALL TO anon
USING (bucket_id <> 'invoice-attachments')
WITH CHECK (bucket_id <> 'invoice-attachments');

-- ------------------------------------------------------------
-- Refresh fully unpaid customer invoices that have passed their due date.
-- Partially paid invoices remain partially_paid.
CREATE OR REPLACE FUNCTION public.refresh_overdue_invoices()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_updated_count integer;
BEGIN
    UPDATE public.invoices i
    SET status = 'overdue',
        updated_at = now()
    WHERE i.direction = 'customer'
      AND i.status = 'sent'
      AND i.due_date IS NOT NULL
      AND i.due_date < CURRENT_DATE
      AND NOT EXISTS (
          SELECT 1
          FROM public.invoice_payments p
          WHERE p.organization_id = i.organization_id
            AND p.invoice_id = i.id
            AND p.status = 'recorded'
      )
      AND NOT EXISTS (
          SELECT 1
          FROM public.invoice_credit_applications c
          WHERE c.organization_id = i.organization_id
            AND c.invoice_id = i.id
            AND c.status = 'applied'
      );

    GET DIAGNOSTICS v_updated_count = ROW_COUNT;
    RETURN v_updated_count;
END;
$$;
REVOKE ALL ON FUNCTION public.refresh_overdue_invoices() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.refresh_overdue_invoices() FROM anon, authenticated;
-- 14. Function permissions
-- ------------------------------------------------------------
REVOKE ALL ON FUNCTION public.assign_invoice_number() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.guard_invoice_item_changes() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.recalculate_invoice_totals() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.validate_invoice_payment() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.validate_invoice_credit_application() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.refresh_invoice_payment_status() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.prevent_invoice_activity_changes() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.protect_invoice_identity() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.prevent_invoice_delete() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.prevent_payment_delete() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.prevent_credit_application_delete() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.validate_invoice_relationships() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.validate_invoice_status() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.log_invoice_activity() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.validate_invoice_attachment_path() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.validate_recurring_invoice_template() FROM PUBLIC;

REVOKE ALL ON FUNCTION public.invoice_is_org_admin(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.invoice_is_org_admin(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.invoice_client_can_view(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.invoice_client_can_view(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.generate_recurring_invoice_draft(uuid, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.generate_recurring_invoice_draft(uuid, date)
TO authenticated;

-- Explicit table privileges are required in addition to RLS policies.
GRANT USAGE ON SCHEMA public TO authenticated;

GRANT SELECT ON public.invoice_number_counters TO authenticated;

GRANT SELECT, INSERT, UPDATE ON public.invoices TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.invoice_items TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.invoice_payments TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.invoice_credit_applications TO authenticated;
GRANT SELECT ON public.invoice_activity TO authenticated;
REVOKE UPDATE ON TABLE public.invoice_attachments
FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, DELETE ON public.invoice_attachments TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.recurring_invoice_templates TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.recurring_invoice_template_items TO authenticated;
REVOKE ALL PRIVILEGES ON TABLE public.recurring_invoice_runs
FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.recurring_invoice_runs TO authenticated;

-- The balance view uses invoker permissions and underlying RLS.
GRANT SELECT ON public.invoice_balances TO authenticated;

-- No direct client-side writes to counters; SECURITY DEFINER trigger
-- performs number allocation. Activity inserts are trigger-only.
REVOKE INSERT, UPDATE, DELETE ON public.invoice_number_counters FROM authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.invoice_activity FROM authenticated;

COMMIT;

-- ============================================================
-- END OF CORRECTED REVIEW DRAFT v4
--
-- AFTER REVIEW, verify:
-- - RLS policies and storage policy names do not conflict with
--   existing project policies.
-- - Your Supabase database supports security_invoker views.
-- - Admin role values are exactly 'Admin'.
-- - Client property assignment uses client_properties.profile_id.
-- - Client portal invoices require client_profile_id to match auth.uid().
-- - Invoice Storage has restrictive guards for authenticated and anonymous roles.
-- - Recurring monthly/quarterly/annual schedules preserve start-date day.
-- - Next recurring date is selected before UPDATE; no LATERAL target-row reference.
-- - Test invoice creation, line items, payment, credit, recurring
--   generation, client visibility, and storage access in a test org.
-- - Confirm application code supplies the intended invoice status,
--   snapshots billing details, and uses the required storage path format.
-- - This script is a reviewed draft, not a substitute for a test migration
--   against a disposable Supabase project and a final schema/policy audit.
-- ============================================================
