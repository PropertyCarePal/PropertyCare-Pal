
-- PropertyCare Pal
-- Runtime Test 7: Recurring invoice generation
-- All test data is rolled back at the end.

BEGIN;

DO $$
DECLARE
    v_org_id uuid;
    v_property_id uuid;

    v_admin_id uuid := gen_random_uuid();
    v_client_user_id uuid := gen_random_uuid();

    v_template_id uuid;
    v_inactive_template_id uuid;
    v_empty_template_id uuid;

    v_invoice_id uuid;
    v_retry_invoice_id uuid;
    v_february_invoice_id uuid;
    v_march_invoice_id uuid;

    v_rejected boolean;
    v_error text;
    v_count integer;
    v_status text;
    v_next_date date;
    v_anchor_day smallint;
    v_active boolean;
    v_total numeric(12,2);

    -- Additional recurrence test variables.
    v_check_template_id uuid;
    v_check_invoice_id uuid;
    v_check_next_date date;
    v_leap_invoice_id uuid;
BEGIN
    -- --------------------------------------------------------
    -- 1. Create organization, property, and test auth users.
    -- --------------------------------------------------------

    INSERT INTO public.organizations (name)
    VALUES ('Recurring Invoice Test Organization')
    RETURNING id INTO v_org_id;

    INSERT INTO public.properties (organization_id, name)
    VALUES (v_org_id, 'Recurring Invoice Test Property')
    RETURNING id INTO v_property_id;

    INSERT INTO auth.users (
        id,
        aud,
        role,
        email,
        encrypted_password,
        email_confirmed_at,
        raw_app_meta_data,
        raw_user_meta_data,
        created_at,
        updated_at,
        is_sso_user,
        is_anonymous
    )
    VALUES
    (
        v_admin_id,
        'authenticated',
        'authenticated',
        'recurring-admin-runtime-test@example.invalid',
        '',
        now(),
        '{}'::jsonb,
        '{}'::jsonb,
        now(),
        now(),
        false,
        false
    ),
    (
        v_client_user_id,
        'authenticated',
        'authenticated',
        'recurring-client-runtime-test@example.invalid',
        '',
        now(),
        '{}'::jsonb,
        '{}'::jsonb,
        now(),
        now(),
        false,
        false
    );

    INSERT INTO public.profiles (
        id,
        organization_id,
        full_name,
        role
    )
    VALUES
    (
        v_admin_id,
        v_org_id,
        'Recurring Test Admin',
        'Admin'
    ),
    (
        v_client_user_id,
        v_org_id,
        'Recurring Test Client',
        'Client'
    );

    -- Simulate an authenticated administrator.
    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin_id::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        json_build_object(
            'sub', v_admin_id::text,
            'role', 'authenticated'
        )::text,
        true
    );

    -- --------------------------------------------------------
    -- 2. Create a monthly template beginning January 31.
    -- --------------------------------------------------------

    INSERT INTO public.recurring_invoice_templates (
        organization_id,
        property_id,
        billing_name,
        billing_email,
        billing_phone,
        billing_address,
        frequency,
        start_date,
        end_date,
        next_invoice_date,
        active,
        notes
    )
    VALUES (
        v_org_id,
        v_property_id,
        'Recurring Test Customer',
        'recurring-customer@example.invalid',
        '555-0100',
        '100 Test Avenue',
        'monthly',
        DATE '2027-01-31',
        DATE '2027-03-31',
        DATE '2027-01-31',
        true,
        'Monthly recurring invoice runtime test'
    )
    RETURNING id INTO v_template_id;

    SELECT schedule_anchor_day
    INTO v_anchor_day
    FROM public.recurring_invoice_templates
    WHERE id = v_template_id;

    IF v_anchor_day <> 31 THEN
        RAISE EXCEPTION
            'Expected schedule anchor day 31, got %.',
            v_anchor_day;
    END IF;

    -- Add one recurring service line item.
    INSERT INTO public.recurring_invoice_template_items (
        organization_id,
        template_id,
        description,
        quantity,
        unit_price,
        tax_rate
    )
    VALUES (
        v_org_id,
        v_template_id,
        'Monthly Property Maintenance',
        2,
        50.00,
        10.00
    );

    -- --------------------------------------------------------
    -- 3. Reject generation by an unauthenticated caller.
    -- --------------------------------------------------------

    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claims', '{}', true);

    v_rejected := false;
    v_error := NULL;

    BEGIN
        PERFORM public.generate_recurring_invoice_draft(
            v_template_id,
            DATE '2027-01-31'
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
        v_error := SQLERRM;
    END;

    IF NOT v_rejected OR v_error NOT LIKE
        '%Only an organization administrator may generate recurring invoices.%'
    THEN
        RAISE EXCEPTION
            'Unauthenticated generation was not rejected correctly. Error: %',
            v_error;
    END IF;

    -- --------------------------------------------------------
    -- 4. Reject generation by a non-admin user.
    -- --------------------------------------------------------

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_client_user_id::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        json_build_object(
            'sub', v_client_user_id::text,
            'role', 'authenticated'
        )::text,
        true
    );

    v_rejected := false;
    v_error := NULL;

    BEGIN
        PERFORM public.generate_recurring_invoice_draft(
            v_template_id,
            DATE '2027-01-31'
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
        v_error := SQLERRM;
    END;

    IF NOT v_rejected OR v_error NOT LIKE
        '%Only an organization administrator may generate recurring invoices.%'
    THEN
        RAISE EXCEPTION
            'Non-admin generation was not rejected correctly. Error: %',
            v_error;
    END IF;

    -- Restore administrator authentication.
    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin_id::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        json_build_object(
            'sub', v_admin_id::text,
            'role', 'authenticated'
        )::text,
        true
    );

    -- --------------------------------------------------------
    -- 5. Reject a scheduled date that is not the next date.
    -- --------------------------------------------------------

    v_rejected := false;
    v_error := NULL;

    BEGIN
        PERFORM public.generate_recurring_invoice_draft(
            v_template_id,
            DATE '2027-01-30'
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
        v_error := SQLERRM;
    END;

    IF NOT v_rejected OR v_error NOT LIKE
        '%Active recurring template not found or scheduled date does not match its next invoice date.%'
    THEN
        RAISE EXCEPTION
            'An incorrect scheduled date was not rejected correctly. Error: %',
            v_error;
    END IF;

    -- --------------------------------------------------------
    -- 6. Generate the January 31 recurring invoice.
    -- --------------------------------------------------------

    v_invoice_id := public.generate_recurring_invoice_draft(
        v_template_id,
        DATE '2027-01-31'
    );

    IF v_invoice_id IS NULL THEN
        RAISE EXCEPTION
            'Recurring invoice generation returned a NULL invoice ID.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.invoices
        WHERE id = v_invoice_id
          AND organization_id = v_org_id
          AND direction = 'customer'
          AND document_type = 'invoice'
          AND source = 'recurring'
          AND status = 'draft'
          AND property_id = v_property_id
          AND billing_name = 'Recurring Test Customer'
          AND billing_email = 'recurring-customer@example.invalid'
          AND billing_phone = '555-0100'
          AND billing_address = '100 Test Avenue'
          AND invoice_date = DATE '2027-01-31'
          AND created_by = v_admin_id
    ) THEN
        RAISE EXCEPTION
            'Generated invoice is missing expected invoice fields or billing snapshot.';
    END IF;

    -- Verify copied line item and calculated invoice total.
    SELECT COUNT(*)
    INTO v_count
    FROM public.invoice_items
    WHERE invoice_id = v_invoice_id
      AND organization_id = v_org_id
      AND description = 'Monthly Property Maintenance'
      AND quantity = 2
      AND unit_price = 50.00
      AND tax_rate = 10.00;

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Expected one correctly copied recurring invoice line item, found %.',
            v_count;
    END IF;

    SELECT total_amount
    INTO v_total
    FROM public.invoices
    WHERE id = v_invoice_id;

    IF v_total <> 110.00 THEN
        RAISE EXCEPTION
            'Expected generated invoice total 110.00, got %.',
            v_total;
    END IF;

    -- Verify the run record.
    SELECT COUNT(*)
    INTO v_count
    FROM public.recurring_invoice_runs
    WHERE organization_id = v_org_id
      AND template_id = v_template_id
      AND scheduled_date = DATE '2027-01-31'
      AND invoice_id = v_invoice_id
      AND status = 'generated';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'January recurring invoice run record was not generated correctly.';
    END IF;

    -- --------------------------------------------------------
    -- 7. Verify January generation advances to February 28.
    -- --------------------------------------------------------

    SELECT next_invoice_date, schedule_anchor_day, active
    INTO v_next_date, v_anchor_day, v_active
    FROM public.recurring_invoice_templates
    WHERE id = v_template_id;

    IF v_next_date <> DATE '2027-02-28'
       OR v_anchor_day <> 31
       OR NOT v_active THEN
        RAISE EXCEPTION
            'Expected next date February 28, anchor day 31, active true. Got date %, anchor %, active %.',
            v_next_date,
            v_anchor_day,
            v_active;
    END IF;

    -- --------------------------------------------------------
    -- 8. Verify retry returns the original January invoice.
    -- --------------------------------------------------------
    RAISE NOTICE 'Retry diagnostic: auth.uid() = %, expected admin = %',
        auth.uid(), v_admin_id;

    RAISE NOTICE 'Retry diagnostic: admin profile = %',
        (
            SELECT jsonb_build_object(
                'id', p.id,
                'organization_id', p.organization_id,
                'role', p.role
            )
            FROM public.profiles p
            WHERE p.id = v_admin_id
        );

    RAISE NOTICE 'Retry diagnostic: template = %',
        (
            SELECT jsonb_build_object(
                'id', t.id,
                'organization_id', t.organization_id,
                'active', t.active,
                'next_invoice_date', t.next_invoice_date
            )
            FROM public.recurring_invoice_templates t
            WHERE t.id = v_template_id
        );
    RAISE NOTICE 'Retry diagnostic: January run = %',
        (
            SELECT jsonb_agg(
                jsonb_build_object(
                    'id', r.id,
                    'organization_id', r.organization_id,
                    'template_id', r.template_id,
                    'scheduled_date', r.scheduled_date,
                    'invoice_id', r.invoice_id,
                    'status', r.status
                )
            )
            FROM public.recurring_invoice_runs r
            WHERE r.template_id = v_template_id
              AND r.scheduled_date = DATE '2027-01-31'
        );
    v_retry_invoice_id := public.generate_recurring_invoice_draft(
        v_template_id,
        DATE '2027-01-31'
    );

    IF v_retry_invoice_id <> v_invoice_id THEN
        RAISE EXCEPTION
            'Retry returned a different invoice ID. Original: %, retry: %.',
            v_invoice_id,
            v_retry_invoice_id;
    END IF;

    SELECT COUNT(*)
    INTO v_count
    FROM public.recurring_invoice_runs
    WHERE organization_id = v_org_id
      AND template_id = v_template_id
      AND scheduled_date = DATE '2027-01-31';

    IF v_count <> 1 THEN
        RAISE EXCEPTION
            'Retry created a duplicate January recurring invoice run.';
    END IF;

    -- --------------------------------------------------------
    -- 9. Generate February 28 and verify March 31 advancement.
    -- --------------------------------------------------------

    v_february_invoice_id := public.generate_recurring_invoice_draft(
        v_template_id,
        DATE '2027-02-28'
    );

    IF v_february_invoice_id IS NULL
       OR v_february_invoice_id = v_invoice_id THEN
        RAISE EXCEPTION
            'February generation did not create a distinct invoice.';
    END IF;

    SELECT next_invoice_date, active
    INTO v_next_date, v_active
    FROM public.recurring_invoice_templates
    WHERE id = v_template_id;

    IF v_next_date <> DATE '2027-03-31' OR NOT v_active THEN
        RAISE EXCEPTION
            'Expected next date March 31 and active true. Got date %, active %.',
            v_next_date,
            v_active;
    END IF;

    -- --------------------------------------------------------
    -- 10. Generate March 31 and verify end-date deactivation.
    -- --------------------------------------------------------

    v_march_invoice_id := public.generate_recurring_invoice_draft(
        v_template_id,
        DATE '2027-03-31'
    );

    IF v_march_invoice_id IS NULL
       OR v_march_invoice_id = v_invoice_id
       OR v_march_invoice_id = v_february_invoice_id THEN
        RAISE EXCEPTION
            'March generation did not create a distinct invoice.';
    END IF;

    SELECT next_invoice_date, active
    INTO v_next_date, v_active
    FROM public.recurring_invoice_templates
    WHERE id = v_template_id;

    IF v_next_date <> DATE '2027-04-30' OR v_active THEN
        RAISE EXCEPTION
            'Expected next date April 30 and template inactive after March 31 end date. Got date %, active %.',
            v_next_date,
            v_active;
    END IF;

    -- --------------------------------------------------------
    -- 11. Reject generation from an inactive template.
    -- --------------------------------------------------------

    INSERT INTO public.recurring_invoice_templates (
        organization_id,
        property_id,
        billing_name,
        frequency,
        start_date,
        next_invoice_date,
        active
    )
    VALUES (
        v_org_id,
        v_property_id,
        'Inactive Template Customer',
        'monthly',
        DATE '2027-01-01',
        DATE '2027-01-01',
        false
    )
    RETURNING id INTO v_inactive_template_id;

    v_rejected := false;
    v_error := NULL;

    BEGIN
        PERFORM public.generate_recurring_invoice_draft(
            v_inactive_template_id,
            DATE '2027-01-01'
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
        v_error := SQLERRM;
    END;

    IF NOT v_rejected OR v_error NOT LIKE
        '%Active recurring template not found or scheduled date does not match its next invoice date.%'
    THEN
        RAISE EXCEPTION
            'Inactive template generation was not rejected correctly. Error: %',
            v_error;
    END IF;

    -- --------------------------------------------------------
    -- 12. Reject a template with no line items.
    -- --------------------------------------------------------

    INSERT INTO public.recurring_invoice_templates (
        organization_id,
        property_id,
        billing_name,
        frequency,
        start_date,
        next_invoice_date,
        active
    )
    VALUES (
        v_org_id,
        v_property_id,
        'Empty Template Customer',
        'monthly',
        DATE '2027-04-01',
        DATE '2027-04-01',
        true
    )
    RETURNING id INTO v_empty_template_id;

    v_rejected := false;
    v_error := NULL;

    BEGIN
        PERFORM public.generate_recurring_invoice_draft(
            v_empty_template_id,
            DATE '2027-04-01'
        );
    EXCEPTION WHEN OTHERS THEN
        v_rejected := true;
        v_error := SQLERRM;
    END;

    IF NOT v_rejected OR v_error NOT LIKE
        '%Recurring invoice template has no line items.%'
    THEN
        RAISE EXCEPTION
            'An empty recurring template was not rejected correctly. Error: %',
            v_error;
    END IF;

    -- The failed generation must not leave a run or invoice behind.
    SELECT COUNT(*)
    INTO v_count
    FROM public.recurring_invoice_runs
    WHERE organization_id = v_org_id
      AND template_id = v_empty_template_id
      AND scheduled_date = DATE '2027-04-01';

    IF v_count <> 0 THEN
        RAISE EXCEPTION
            'Failed empty-template generation left a recurring run record behind.';
    END IF;

    SELECT next_invoice_date, active
    INTO v_next_date, v_active
    FROM public.recurring_invoice_templates
    WHERE id = v_empty_template_id;

    IF v_next_date <> DATE '2027-04-01' OR NOT v_active THEN
        RAISE EXCEPTION
            'Failed empty-template generation incorrectly changed the template schedule.';
    END IF;

    -- --------------------------------------------------------
    -- 13. Verify weekly recurrence.
    -- --------------------------------------------------------

    -- Weekly: January 4 advances to January 11.
    INSERT INTO public.recurring_invoice_templates (
        organization_id, property_id, billing_name,
        frequency, start_date, next_invoice_date, active
    )
    VALUES (
        v_org_id, v_property_id, 'Weekly Test',
        'weekly', DATE '2027-01-04',
        DATE '2027-01-04', true
    )
    RETURNING id INTO v_check_template_id;

    INSERT INTO public.recurring_invoice_template_items (
        organization_id, template_id, description,
        quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_check_template_id, 'Weekly Service',
        1, 50.00, 0
    );

    v_check_invoice_id :=
        public.generate_recurring_invoice_draft(
            v_check_template_id, DATE '2027-01-04'
        );

    SELECT next_invoice_date
    INTO v_check_next_date
    FROM public.recurring_invoice_templates
    WHERE id = v_check_template_id;

    IF v_check_invoice_id IS NULL
       OR v_check_next_date <> DATE '2027-01-11' THEN
        RAISE EXCEPTION
            'Weekly recurrence failed. Expected January 11, got %.',
            v_check_next_date;
    END IF;

    -- ----------------------------------------------------
    -- 14. Verify quarterly recurrence.
    -- ----------------------------------------------------

    INSERT INTO public.recurring_invoice_templates (
        organization_id, property_id, billing_name,
        frequency, start_date, next_invoice_date, active
    )
    VALUES (
        v_org_id, v_property_id, 'Quarterly Test',
        'quarterly', DATE '2027-01-31',
        DATE '2027-01-31', true
    )
    RETURNING id INTO v_check_template_id;

    INSERT INTO public.recurring_invoice_template_items (
        organization_id, template_id, description,
        quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_check_template_id, 'Quarterly Service',
        1, 150.00, 0
    );

    v_check_invoice_id :=
        public.generate_recurring_invoice_draft(
            v_check_template_id, DATE '2027-01-31'
        );

    SELECT next_invoice_date
    INTO v_check_next_date
    FROM public.recurring_invoice_templates
    WHERE id = v_check_template_id;

    IF v_check_invoice_id IS NULL
       OR v_check_next_date <> DATE '2027-04-30' THEN
        RAISE EXCEPTION
            'Quarterly recurrence failed. Expected April 30, got %.',
            v_check_next_date;
    END IF;

    -- ----------------------------------------------------
    -- 15. Verify monthly leap-year handling.
    -- ----------------------------------------------------

    INSERT INTO public.recurring_invoice_templates (
        organization_id, property_id, billing_name,
        frequency, start_date, next_invoice_date, active
    )
    VALUES (
        v_org_id, v_property_id, 'Leap Year Monthly Test',
        'monthly', DATE '2028-01-31',
        DATE '2028-01-31', true
    )
    RETURNING id INTO v_check_template_id;

    INSERT INTO public.recurring_invoice_template_items (
        organization_id, template_id, description,
        quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_check_template_id, 'Leap Year Service',
        1, 50.00, 0
    );

    v_leap_invoice_id :=
        public.generate_recurring_invoice_draft(
            v_check_template_id, DATE '2028-01-31'
        );

    SELECT next_invoice_date
    INTO v_check_next_date
    FROM public.recurring_invoice_templates
    WHERE id = v_check_template_id;

    IF v_leap_invoice_id IS NULL
       OR v_check_next_date <> DATE '2028-02-29' THEN
        RAISE EXCEPTION
            'Leap-year February advancement failed. Expected February 29, got %.',
            v_check_next_date;
    END IF;

    -- February 29 must preserve the original day-31 anchor.
    v_check_invoice_id :=
        public.generate_recurring_invoice_draft(
            v_check_template_id, DATE '2028-02-29'
        );

    SELECT next_invoice_date
    INTO v_check_next_date
    FROM public.recurring_invoice_templates
    WHERE id = v_check_template_id;

    IF v_check_invoice_id IS NULL
       OR v_check_next_date <> DATE '2028-03-31' THEN
        RAISE EXCEPTION
            'Leap-year March advancement failed. Expected March 31, got %.',
            v_check_next_date;
    END IF;

    -- ----------------------------------------------------
    -- 16. Verify annual recurrence across leap day.
    -- ----------------------------------------------------

    INSERT INTO public.recurring_invoice_templates (
        organization_id, property_id, billing_name,
        frequency, start_date, next_invoice_date, active
    )
    VALUES (
        v_org_id, v_property_id, 'Annual Leap Year Test',
        'annually', DATE '2028-02-29',
        DATE '2028-02-29', true
    )
    RETURNING id INTO v_check_template_id;

    INSERT INTO public.recurring_invoice_template_items (
        organization_id, template_id, description,
        quantity, unit_price, tax_rate
    )
    VALUES (
        v_org_id, v_check_template_id, 'Annual Service',
        1, 500.00, 0
    );

    v_check_invoice_id :=
        public.generate_recurring_invoice_draft(
            v_check_template_id, DATE '2028-02-29'
        );

    SELECT next_invoice_date
    INTO v_check_next_date
    FROM public.recurring_invoice_templates
    WHERE id = v_check_template_id;

    IF v_check_invoice_id IS NULL
       OR v_check_next_date <> DATE '2029-02-28' THEN
        RAISE EXCEPTION
            'Annual leap-year advancement failed. Expected February 28, 2029, got %.',
            v_check_next_date;
    END IF;

    RAISE NOTICE
        'Weekly, quarterly, monthly leap-year, and annual recurrence tests passed.';

    RAISE NOTICE
        'Runtime Test 7 passed: recurring invoice authorization, generation, billing snapshots, line items, monthly date advancement, month-end anchoring, retry idempotency, inactive templates, and empty-template rollback verified.';
END;
$$;

ROLLBACK;

SELECT 'Runtime Test 7 passed' AS result;
