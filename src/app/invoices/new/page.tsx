"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import AppLayout from "@/components/AppLayout";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/lib/supabase";

type Property = {
  id: string;
  name: string;
  address: string | null;
  city: string | null;
  state: string | null;
  zip_code: string | null;
  owner_name: string | null;
  owner_email: string | null;
  owner_phone: string | null;
};

type LineItem = {
  id: number;
  description: string;
  quantity: string;
  unit_price: string;
  tax_rate: string;
};

function localDateString(date: Date) {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function datePlusDays(days: number) {
  const date = new Date();
  date.setDate(date.getDate() + days);
  return localDateString(date);
}

function money(value: number) {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
  }).format(value);
}

function roundMoney(value: number) {
  return Math.round((value + Number.EPSILON) * 100) / 100;
}

export default function NewInvoicePage() {
  const { user, role, loading } = useAuth();
  const router = useRouter();

  const [properties, setProperties] = useState<Property[]>([]);
  const [propertiesLoading, setPropertiesLoading] = useState(true);
  const [organizationId, setOrganizationId] = useState("");

  const [propertyId, setPropertyId] = useState("");
  const [billingName, setBillingName] = useState("");
  const [billingEmail, setBillingEmail] = useState("");
  const [billingPhone, setBillingPhone] = useState("");
  const [billingAddress, setBillingAddress] = useState("");

  const [invoiceDate, setInvoiceDate] = useState(() => localDateString(new Date()));
  const [dueDate, setDueDate] = useState(() => datePlusDays(30));
  const [notes, setNotes] = useState("");

  const [items, setItems] = useState<LineItem[]>([
    { id: 1, description: "", quantity: "1", unit_price: "0", tax_rate: "0" },
  ]);

  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    if (loading) return;

    if (!user) {
      router.push("/login");
      return;
    }

    if (role === "Client") {
      router.push("/client-portal");
      return;
    }

    if (role !== "Admin") {
      setError("You do not have permission to create invoices.");
      setPropertiesLoading(false);
      return;
    }

    const currentUser = user;
    let cancelled = false;

    async function loadProperties() {
      setPropertiesLoading(true);
      setError("");

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id")
        .eq("id", currentUser.id)
        .single();

      if (cancelled) return;

      if (profileError || !profile?.organization_id) {
        setError(profileError?.message || "Could not find your organization.");
        setPropertiesLoading(false);
        return;
      }

      setOrganizationId(profile.organization_id);

      const { data, error: propertyError } = await supabase
        .from("properties")
        .select(
          "id,name,address,city,state,zip_code,owner_name,owner_email,owner_phone"
        )
        .eq("organization_id", profile.organization_id)
        .order("name", { ascending: true });

      if (cancelled) return;

      if (propertyError) {
        setError(propertyError.message);
      } else {
        setProperties((data || []) as Property[]);
      }

      setPropertiesLoading(false);
    }

    loadProperties();

    return () => {
      cancelled = true;
    };
  }, [user, role, loading, router]);

  function handlePropertyChange(selectedId: string) {
    setPropertyId(selectedId);

    const property = properties.find((item) => item.id === selectedId);

    if (!property) {
      setBillingName("");
      setBillingEmail("");
      setBillingPhone("");
      setBillingAddress("");
      return;
    }

    const address = [
      property.address,
      property.city,
      property.state,
      property.zip_code,
    ]
      .filter(Boolean)
      .join(", ");

    setBillingName(property.owner_name || "");
    setBillingEmail(property.owner_email || "");
    setBillingPhone(property.owner_phone || "");
    setBillingAddress(address);
  }

  function updateItem(
    id: number,
    field: keyof Omit<LineItem, "id">,
    value: string
  ) {
    setItems((current) =>
      current.map((item) =>
        item.id === id ? { ...item, [field]: value } : item
      )
    );
  }

  function addItem() {
    setItems((current) => {
      const nextId =
        current.length > 0
          ? Math.max(...current.map((item) => item.id)) + 1
          : 1;

      return [
        ...current,
        {
          id: nextId,
          description: "",
          quantity: "1",
          unit_price: "0",
          tax_rate: "0",
        },
      ];
    });
  }

  function removeItem(id: number) {
    setItems((current) => current.filter((item) => item.id !== id));
  }

  const calculatedItems = items.map((item) => {
    const quantity = Number(item.quantity);
    const unitPrice = Number(item.unit_price);
    const taxRate = Number(item.tax_rate);
    const subtotal = quantity * unitPrice;
    const tax = subtotal * (taxRate / 100);

    return { subtotal, tax };
  });

  const subtotal = roundMoney(
    calculatedItems.reduce((sum, item) => sum + item.subtotal, 0)
  );
  const taxTotal = roundMoney(
    calculatedItems.reduce((sum, item) => sum + item.tax, 0)
  );
  const total = roundMoney(subtotal + taxTotal);

  async function handleSaveDraft(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError("");

    if (!organizationId) {
      setError("Your organization could not be identified. Please reload the page.");
      return;
    }

    if (!propertyId) {
      setError("Please select a property.");
      return;
    }

    if (!billingName.trim()) {
      setError("Please enter a billing name.");
      return;
    }

    if (!invoiceDate) {
      setError("Please select an invoice date.");
      return;
    }

    if (items.length === 0) {
      setError("Please add at least one line item.");
      return;
    }

    const preparedItems = items.map((item) => ({
      organization_id: organizationId,
      description: item.description.trim(),
      quantity: Number(item.quantity),
      unit_price: Number(item.unit_price),
      tax_rate: Number(item.tax_rate),
    }));

    for (const item of preparedItems) {
      if (!item.description) {
        setError("Every line item needs a description.");
        return;
      }

      if (!Number.isFinite(item.quantity) || item.quantity <= 0) {
        setError("Each line item quantity must be greater than zero.");
        return;
      }

      if (!Number.isFinite(item.unit_price) || item.unit_price < 0) {
        setError("Line item prices must be zero or greater.");
        return;
      }

      if (
        !Number.isFinite(item.tax_rate) ||
        item.tax_rate < 0 ||
        item.tax_rate > 100
      ) {
        setError("Tax rates must be between 0 and 100.");
        return;
      }
    }

    setSaving(true);

    const { data: invoice, error: invoiceError } = await supabase
      .from("invoices")
      .insert({
        organization_id: organizationId,
        direction: "customer",
        document_type: "invoice",
        source: "manual",
        status: "draft",
        property_id: propertyId,
        billing_name: billingName.trim(),
        billing_email: billingEmail.trim() || null,
        billing_phone: billingPhone.trim() || null,
        billing_address: billingAddress.trim() || null,
        invoice_date: invoiceDate,
        due_date: dueDate || null,
        notes: notes.trim() || null,
      })
      .select("id,invoice_number")
      .single();

    if (invoiceError || !invoice) {
      setError(invoiceError?.message || "The invoice could not be created.");
      setSaving(false);
      return;
    }

    const invoiceItems = preparedItems.map((item) => ({
      ...item,
      invoice_id: invoice.id,
    }));

    const { error: itemsError } = await supabase
      .from("invoice_items")
      .insert(invoiceItems);

    if (itemsError) {
      setError(
        `Draft ${invoice.invoice_number} was created, but its line items could not be saved. The draft has been preserved. Please return to the invoice list and contact an administrator before trying again. Details: ${itemsError.message}`
      );
      setSaving(false);
      return;
    }

    router.push("/invoices");
    router.refresh();
  }

  if (loading || propertiesLoading) {
    return (
      <AppLayout>
        <div className="p-8 text-gray-600">Loading invoice form...</div>
      </AppLayout>
    );
  }

  return (
    <AppLayout>
      <div className="mx-auto max-w-5xl space-y-6">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h1 className="text-2xl font-bold text-gray-900">
              New Customer Invoice
            </h1>
            <p className="mt-1 text-sm text-gray-600">
              Create a customer invoice and save it as a draft.
            </p>
          </div>

          <button
            type="button"
            onClick={() => router.push("/invoices")}
            className="rounded-lg border border-gray-300 bg-white px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50"
          >
            Cancel
          </button>
        </div>

        {error && (
          <div className="rounded-lg border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {error}
          </div>
        )}

        <form onSubmit={handleSaveDraft} className="space-y-6">
          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-4 text-lg font-semibold text-gray-900">
              Property and Billing Information
            </h2>

            <div className="grid gap-4 md:grid-cols-2">
              <div className="md:col-span-2">
                <label className="mb-1 block text-sm font-medium text-gray-700">
                  Property *
                </label>
                <select
                  value={propertyId}
                  onChange={(event) => handlePropertyChange(event.target.value)}
                  required
                  className="w-full rounded-lg border border-gray-300 px-3 py-2 text-gray-900"
                >
                  <option value="">Select a property</option>
                  {properties.map((property) => (
                    <option key={property.id} value={property.id}>
                      {property.name}
                    </option>
                  ))}
                </select>
                {properties.length === 0 && (
                  <p className="mt-1 text-sm text-amber-700">
                    No properties were found for your organization.
                  </p>
                )}
              </div>

              <div>
                <label className="mb-1 block text-sm font-medium text-gray-700">
                  Billing Name *
                </label>
                <input
                  value={billingName}
                  onChange={(event) => setBillingName(event.target.value)}
                  required
                  className="w-full rounded-lg border border-gray-300 px-3 py-2"
                />
              </div>

              <div>
                <label className="mb-1 block text-sm font-medium text-gray-700">
                  Billing Email
                </label>
                <input
                  type="email"
                  value={billingEmail}
                  onChange={(event) => setBillingEmail(event.target.value)}
                  className="w-full rounded-lg border border-gray-300 px-3 py-2"
                />
              </div>

              <div>
                <label className="mb-1 block text-sm font-medium text-gray-700">
                  Billing Phone
                </label>
                <input
                  value={billingPhone}
                  onChange={(event) => setBillingPhone(event.target.value)}
                  className="w-full rounded-lg border border-gray-300 px-3 py-2"
                />
              </div>

              <div>
                <label className="mb-1 block text-sm font-medium text-gray-700">
                  Billing Address
                </label>
                <input
                  value={billingAddress}
                  onChange={(event) => setBillingAddress(event.target.value)}
                  className="w-full rounded-lg border border-gray-300 px-3 py-2"
                />
              </div>
            </div>

            <p className="mt-3 text-xs text-gray-500">
              Billing details are initially copied from the selected property.
              You can edit them for this invoice.
            </p>
          </section>

          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-4 text-lg font-semibold text-gray-900">
              Invoice Details
            </h2>

            <div className="grid gap-4 md:grid-cols-2">
              <div>
                <label className="mb-1 block text-sm font-medium text-gray-700">
                  Invoice Date *
                </label>
                <input
                  type="date"
                  value={invoiceDate}
                  onChange={(event) => setInvoiceDate(event.target.value)}
                  required
                  className="w-full rounded-lg border border-gray-300 px-3 py-2"
                />
              </div>

              <div>
                <label className="mb-1 block text-sm font-medium text-gray-700">
                  Due Date
                </label>
                <input
                  type="date"
                  value={dueDate}
                  min={invoiceDate || undefined}
                  onChange={(event) => setDueDate(event.target.value)}
                  className="w-full rounded-lg border border-gray-300 px-3 py-2"
                />
                <p className="mt-1 text-xs text-gray-500">
                  Defaults to 30 days after today. You can change it.
                </p>
              </div>
            </div>
          </section>

          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
              <h2 className="text-lg font-semibold text-gray-900">
                Line Items
              </h2>
              <button
                type="button"
                onClick={addItem}
                className="rounded-lg border border-gray-300 px-3 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50"
              >
                + Add Line Item
              </button>
            </div>

            <div className="space-y-4">
              {items.map((item, index) => (
                <div
                  key={item.id}
                  className="rounded-lg border border-gray-200 p-4"
                >
                  <div className="mb-3 flex items-center justify-between">
                    <h3 className="text-sm font-semibold text-gray-800">
                      Item {index + 1}
                    </h3>
                    {items.length > 1 && (
                      <button
                        type="button"
                        onClick={() => removeItem(item.id)}
                        className="text-sm text-red-600 hover:text-red-800"
                      >
                        Remove
                      </button>
                    )}
                  </div>

                  <div className="grid gap-3 md:grid-cols-4">
                    <div className="md:col-span-4">
                      <label className="mb-1 block text-xs font-medium text-gray-600">
                        Description *
                      </label>
                      <input
                        value={item.description}
                        onChange={(event) =>
                          updateItem(item.id, "description", event.target.value)
                        }
                        required
                        placeholder="Service or product description"
                        className="w-full rounded-lg border border-gray-300 px-3 py-2"
                      />
                    </div>

                    <div>
                      <label className="mb-1 block text-xs font-medium text-gray-600">
                        Quantity
                      </label>
                      <input
                        type="number"
                        min="0.001"
                        step="0.001"
                        value={item.quantity}
                        onChange={(event) =>
                          updateItem(item.id, "quantity", event.target.value)
                        }
                        required
                        className="w-full rounded-lg border border-gray-300 px-3 py-2"
                      />
                    </div>

                    <div>
                      <label className="mb-1 block text-xs font-medium text-gray-600">
                        Unit Price ($)
                      </label>
                      <input
                        type="number"
                        min="0"
                        step="0.01"
                        value={item.unit_price}
                        onChange={(event) =>
                          updateItem(item.id, "unit_price", event.target.value)
                        }
                        required
                        className="w-full rounded-lg border border-gray-300 px-3 py-2"
                      />
                    </div>

                    <div>
                      <label className="mb-1 block text-xs font-medium text-gray-600">
                        Tax Rate (%)
                      </label>
                      <input
                        type="number"
                        min="0"
                        max="100"
                        step="0.01"
                        value={item.tax_rate}
                        onChange={(event) =>
                          updateItem(item.id, "tax_rate", event.target.value)
                        }
                        required
                        className="w-full rounded-lg border border-gray-300 px-3 py-2"
                      />
                    </div>

                    <div className="flex items-end">
                      <div className="w-full rounded-lg bg-gray-50 px-3 py-2">
                        <div className="text-xs text-gray-500">Line Total</div>
                        <div className="font-semibold text-gray-900">
                          {money(
                            roundMoney(
                              calculatedItems[index]?.subtotal +
                                calculatedItems[index]?.tax || 0
                            )
                          )}
                        </div>
                      </div>
                    </div>
                  </div>
                </div>
              ))}
            </div>

            <div className="mt-6 ml-auto max-w-sm space-y-2 border-t border-gray-200 pt-4">
              <div className="flex justify-between text-sm text-gray-600">
                <span>Subtotal</span>
                <span>{money(subtotal)}</span>
              </div>
              <div className="flex justify-between text-sm text-gray-600">
                <span>Tax</span>
                <span>{money(taxTotal)}</span>
              </div>
              <div className="flex justify-between border-t border-gray-200 pt-3 text-lg font-bold text-gray-900">
                <span>Total</span>
                <span>{money(total)}</span>
              </div>
              <p className="text-xs text-gray-500">
                Totals are calculated here for review and recalculated by the
                database when the line items are saved.
              </p>
            </div>
          </section>

          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-3 text-lg font-semibold text-gray-900">
              Customer Notes
            </h2>
            <textarea
              value={notes}
              onChange={(event) => setNotes(event.target.value)}
              rows={3}
              placeholder="Optional notes to appear on the invoice..."
              className="w-full rounded-lg border border-gray-300 px-3 py-2"
            />
          </section>

          <div className="flex flex-wrap justify-end gap-3 pb-8">
            <button
              type="button"
              onClick={() => router.push("/invoices")}
              disabled={saving}
              className="rounded-lg border border-gray-300 bg-white px-5 py-2.5 text-sm font-medium text-gray-700 hover:bg-gray-50 disabled:opacity-50"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={saving || properties.length === 0}
              className="rounded-lg bg-gray-900 px-5 py-2.5 text-sm font-semibold text-white hover:bg-gray-800 disabled:cursor-not-allowed disabled:opacity-50"
            >
              {saving ? "Saving Draft..." : "Save as Draft"}
            </button>
          </div>
        </form>
      </div>
    </AppLayout>
  );
}