BEGIN;

CREATE TABLE public.assets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id uuid NOT NULL
        REFERENCES public.organizations(id) ON DELETE CASCADE,
    property_id uuid NOT NULL
        REFERENCES public.properties(id) ON DELETE CASCADE,
    name text NOT NULL,
    asset_type text,
    manufacturer text,
    model text,
    serial_number text,
    install_date date,
    status text,
    notes text,
    created_at timestamptz DEFAULT now()
);

-- Match the live work-order property/organization integrity rule.
CREATE UNIQUE INDEX properties_organization_id_id_test_unique
    ON public.properties (organization_id, id);
ALTER TABLE public.work_orders
    ADD CONSTRAINT work_orders_property_org_fkey
    FOREIGN KEY (organization_id, property_id)
    REFERENCES public.properties (organization_id, id);

-- Test records use fixed UUIDs for repeatable assertions.
INSERT INTO public.organizations (id, name)
VALUES
    ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'Asset Repair Test Org A'),
    ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'Asset Repair Test Org B');

INSERT INTO public.properties (id, organization_id, name)
VALUES
    ('aaaaaaaa-0001-4000-8000-000000000001',
     'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
     'Asset Repair Test Property A'),
    ('aaaaaaaa-0004-4000-8000-000000000004',
     'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
     'Asset Repair Test Property A2'),
    ('bbbbbbbb-0001-4000-8000-000000000001',
     'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
     'Asset Repair Test Property B');

INSERT INTO public.assets (
    id, organization_id, property_id, name, status
)
VALUES
    ('aaaaaaaa-0002-4000-8000-000000000002',
     'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
     'aaaaaaaa-0001-4000-8000-000000000001',
     'Test HVAC A', 'Needs Repair'),
    ('aaaaaaaa-0005-4000-8000-000000000005',
     'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
     'aaaaaaaa-0004-4000-8000-000000000004',
     'Test HVAC A2', 'Needs Repair'),
    ('bbbbbbbb-0002-4000-8000-000000000002',
     'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
     'bbbbbbbb-0001-4000-8000-000000000001',
     'Test HVAC B', 'Needs Repair');

INSERT INTO public.work_orders (
    id, organization_id, property_id, title, status, priority
)
VALUES (
    'aaaaaaaa-0003-4000-8000-000000000003',
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    'aaaaaaaa-0001-4000-8000-000000000001',
    'Existing Unlinked Work Order',
    'Open',
    'Medium'
);

COMMIT;
