"use client";

import { useEffect, useState } from "react";
import { useParams, useRouter } from "next/navigation";
import { supabase } from "@/lib/supabase";
import { useAuth } from "@/contexts/AuthContext";
import AppLayout from "@/components/AppLayout";

type Invoice = {
  id: string;
  invoice_number: string;
  status: string;
  direction: string;
  document_type: string;
  source: string;
  property_id: string | null;
  billing_name: string | null;
  billing_email: string | null;
  billing_phone: string | null;
  billing_address: string | null;
  invoice_date: string;
  due_date: string | null;
  subtotal: number;
  tax_total: number;
  total_amount: number;
  notes: string | null;
  internal_notes: string | null;
};

type InvoiceItem = {
  id: string;
  description: string;
  quantity: number;
  unit_price: number;
  tax_rate: number;
  line_subtotal: number;
  tax_amount: number;
};

type Payment = {
  id: string;
  amount: number;
  payment_date: string;
  payment_method: string | null;
  reference_number: string | null;
  notes: string | null;
  status: "recorded" | "void";
  void_reason: string | null;
};

type Activity = {
  id: string;
  activity_type: string;
  description: string | null;
  created_at: string;
};

type Property = {
  id: string;
  name: string;
  address: string | null;
  city: string | null;
  state: string | null;
  zip_code: string | null;
};

type Balance = {
  amount_paid: number;
  amount_credited: number;
  balance_due: number;
  is_past_due: boolean;
};

const currency = (value: number | string | null | undefined) =>
  new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
  }).format(Number(value ?? 0));

const formatDate = (value: string | null | undefined) => {
  if (!value) return "â€”";
  const date = new Date(`${value.slice(0, 10)}T00:00:00`);
  return Number.isNaN(date.getTime())
    ? "â€”"
    : date.toLocaleDateString("en-US", {
        month: "short",
        day: "numeric",
        year: "numeric",
      });
};

const formatDateTime = (value: string) => {
  const date = new Date(value);
  return Number.isNaN(date.getTime())
    ? "â€”"
    : date.toLocaleString("en-US", {
        month: "short",
        day: "numeric",
        year: "numeric",
        hour: "numeric",
        minute: "2-digit",
      });
};

const readable = (value: string) =>
  value.replaceAll("_", " ").replace(/\b\w/g, (letter) => letter.toUpperCase());

export default function InvoiceDetailPage() {
  const params = useParams();
  const router = useRouter();
  const { user, loading } = useAuth();

  const invoiceId = String(params.id ?? "");

  const [invoice, setInvoice] = useState<Invoice | null>(null);
  const [items, setItems] = useState<InvoiceItem[]>([]);
  const [payments, setPayments] = useState<Payment[]>([]);
  const [activity, setActivity] = useState<Activity[]>([]);
  const [property, setProperty] = useState<Property | null>(null);
  const [balance, setBalance] = useState<Balance | null>(null);
  const [pageLoading, setPageLoading] = useState(true);
  const [error, setError] = useState("");
  const [organizationId, setOrganizationId] = useState("");
  const [refreshToken, setRefreshToken] = useState(0);
  const [showPaymentForm, setShowPaymentForm] = useState(false);
  const [paymentAmount, setPaymentAmount] = useState("");
  const [paymentDate, setPaymentDate] = useState(() => {
    const today = new Date();
    return new Date(today.getTime() - today.getTimezoneOffset() * 60000)
      .toISOString()
      .slice(0, 10);
  });
  const [paymentMethod, setPaymentMethod] = useState("");
  const [paymentReference, setPaymentReference] = useState("");
  const [paymentNotes, setPaymentNotes] = useState("");
  const [paymentSaving, setPaymentSaving] = useState(false);
  const [paymentError, setPaymentError] = useState("");
  const [voidingPaymentId, setVoidingPaymentId] = useState("");
  const [voidReason, setVoidReason] = useState("");
  const [voidSaving, setVoidSaving] = useState(false);
  const [voidError, setVoidError] = useState("");

  useEffect(() => {
    if (loading) return;

    if (!user) {
      router.replace("/login");
      return;
    }

    let cancelled = false;

    async function loadInvoice() {
      setPageLoading(true);
      setError("");

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id, role")
        .eq("id", user!.id)
        .single();

      if (profileError || !profile?.organization_id) {
        if (!cancelled) {
          setError("Unable to verify your account organization.");
          setPageLoading(false);
        }
        return;
      }

      if (profile.role !== "Admin") {
        router.replace("/client-portal");
        return;
      }

      const organizationId = profile.organization_id;
      setOrganizationId(organizationId);

      const { data: invoiceData, error: invoiceError } = await supabase
        .from("invoices")
        .select("*")
        .eq("id", invoiceId)
        .eq("organization_id", organizationId)
        .eq("direction", "customer")
        .single();

      if (invoiceError || !invoiceData) {
        if (!cancelled) {
          setError("Invoice not found, or you do not have access to it.");
          setPageLoading(false);
        }
        return;
      }

      const [
        itemsResult,
        paymentsResult,
        activityResult,
        balanceResult,
        propertyResult,
      ] = await Promise.all([
        supabase
          .from("invoice_items")
          .select("*")
          .eq("invoice_id", invoiceId)
          .eq("organization_id", organizationId)
          .order("created_at", { ascending: true }),

        supabase
          .from("invoice_payments")
          .select("*")
          .eq("invoice_id", invoiceId)
          .eq("organization_id", organizationId)
          .eq("payment_type", "received")
          .in("status", ["recorded", "void"])
          .order("payment_date", { ascending: false }),

        supabase
          .from("invoice_activity")
          .select("*")
          .eq("invoice_id", invoiceId)
          .eq("organization_id", organizationId)
          .order("created_at", { ascending: false }),

        supabase
          .from("invoice_balances")
          .select("*")
          .eq("invoice_id", invoiceId)
          .eq("organization_id", organizationId)
          .maybeSingle(),

        invoiceData.property_id
          ? supabase
              .from("properties")
              .select("id, name, address, city, state, zip_code")
              .eq("id", invoiceData.property_id)
              .eq("organization_id", organizationId)
              .maybeSingle()
          : Promise.resolve({ data: null, error: null }),
      ]);

      if (cancelled) return;

      if (itemsResult.error) {
        setError("Unable to load invoice line items.");
        setPageLoading(false);
        return;
      }

      if (paymentsResult.error || activityResult.error) {
        setError("Unable to load invoice payment or activity history.");
        setPageLoading(false);
        return;
      }

      setInvoice(invoiceData as Invoice);
      setItems((itemsResult.data ?? []) as InvoiceItem[]);
      setPayments((paymentsResult.data ?? []) as Payment[]);
      setActivity((activityResult.data ?? []) as Activity[]);
      setBalance((balanceResult.data ?? null) as Balance | null);
      setProperty((propertyResult.data ?? null) as Property | null);
      setPageLoading(false);
    }

    loadInvoice();

    return () => {
      cancelled = true;
    };
  }, [loading, user, invoiceId, router, refreshToken]);

  async function handleRecordPayment() {
    if (!invoice || !organizationId) {
      setPaymentError("Invoice or organization information is unavailable.");
      return;
    }

    const amount = Number(paymentAmount);
    const balanceDue = Number(balance?.balance_due ?? invoice.total_amount);

    if (!Number.isFinite(amount) || amount <= 0) {
      setPaymentError("Enter a valid payment amount greater than zero.");
      return;
    }

    if (amount > balanceDue + 0.001) {
      setPaymentError("Payment cannot exceed the outstanding balance.");
      return;
    }

    if (
      invoice.document_type !== "invoice" ||
      !["sent", "partially_paid", "overdue"].includes(invoice.status)
    ) {
      setPaymentError("Payments can only be recorded on issued invoices.");
      return;
    }

    setPaymentSaving(true);
    setPaymentError("");

    const { error: insertError } = await supabase
      .from("invoice_payments")
      .insert({
        organization_id: organizationId,
        invoice_id: invoice.id,
        payment_type: "received",
        amount,
        payment_date: paymentDate,
        payment_method: paymentMethod.trim() || null,
        reference_number: paymentReference.trim() || null,
        notes: paymentNotes.trim() || null,
        status: "recorded",
      });

    if (insertError) {
      setPaymentError(insertError.message || "Unable to record payment.");
      setPaymentSaving(false);
      return;
    }

    setPaymentAmount("");
    setPaymentMethod("");
    setPaymentReference("");
    setPaymentNotes("");
    setShowPaymentForm(false);
    setPaymentSaving(false);
    setRefreshToken((current) => current + 1);
  }
  async function handleVoidPayment() {
    if (!invoice || !organizationId || !voidingPaymentId) {
      setVoidError("Payment information is unavailable.");
      return;
    }

    const reason = voidReason.trim();

    if (!reason) {
      setVoidError("Enter a reason for voiding this payment.");
      return;
    }

    setVoidSaving(true);
    setVoidError("");

    const { data, error: updateError } = await supabase
      .from("invoice_payments")
      .update({
        status: "void",
        void_reason: reason,
      })
      .eq("id", voidingPaymentId)
      .eq("invoice_id", invoice.id)
      .eq("organization_id", organizationId)
      .eq("payment_type", "received")
      .eq("status", "recorded")
      .select("id")
      .single();

    if (updateError || !data) {
      setVoidError(updateError?.message || "Unable to void payment.");
      setVoidSaving(false);
      return;
    }

    setVoidingPaymentId("");
    setVoidReason("");
    setVoidSaving(false);
    setRefreshToken((current) => current + 1);
  }
  if (loading || pageLoading) {
    return (
      <AppLayout>
        <div className="p-8 text-sm text-gray-500">Loading invoice...</div>
      </AppLayout>
    );
  }

  if (error || !invoice) {
    return (
      <AppLayout>
        <div className="mx-auto max-w-4xl p-6">
          <button
            onClick={() => router.push("/invoices")}
            className="mb-6 text-sm font-semibold text-[#183b59] hover:underline"
          >
            â† Back to Invoices
          </button>
          <div className="rounded-xl border border-red-200 bg-red-50 p-5 text-sm text-red-700">
            {error || "Invoice could not be loaded."}
          </div>
        </div>
      </AppLayout>
    );
  }

  const isPastDue = Boolean(balance?.is_past_due);
  const balanceDue = Number(balance?.balance_due ?? invoice.total_amount);
  const canRecordPayment =
    invoice.document_type === "invoice" &&
    ["sent", "partially_paid", "overdue"].includes(invoice.status) &&
    balanceDue > 0;
  const displayStatus = isPastDue ? "Overdue" : readable(invoice.status);
  const statusClass = isPastDue
    ? "bg-red-100 text-red-800"
    : invoice.status === "paid"
      ? "bg-green-100 text-green-800"
      : invoice.status === "draft"
        ? "bg-gray-100 text-gray-700"
        : "bg-blue-100 text-blue-800";

  const propertyAddress = property
    ? [
        property.address,
        [property.city, property.state, property.zip_code]
          .filter(Boolean)
          .join(", "),
      ]
          .filter(Boolean)
          .join(", ")
    : "";

  return (
    <AppLayout>
      <div className="mx-auto max-w-6xl space-y-6 p-6">
        <div className="flex flex-wrap items-center justify-between gap-4">
          <div>
            <button
              onClick={() => router.push("/invoices")}
              className="mb-3 text-sm font-semibold text-[#183b59] hover:underline"
            >
              â† Back to Invoices
            </button>
            <h1 className="text-2xl font-bold text-[#102A43]">
              {invoice.invoice_number}
            </h1>
            <p className="mt-1 text-sm text-gray-500">Customer invoice details</p>
          </div>

          <div className="flex items-center gap-3">
            {invoice.status === "draft" && (
              <button
                type="button"
                onClick={() => router.push(`/invoices/${invoice.id}/edit`)}
                className="rounded-lg bg-[#183b59] px-4 py-2 text-sm font-semibold text-white hover:bg-[#102A43]"
              >
                Edit Draft
              </button>
            )}
            <span
              className={`rounded-full px-3 py-1.5 text-sm font-semibold ${statusClass}`}
            >
              {displayStatus}
            </span>
          </div>
        </div>

        <div className="grid gap-6 lg:grid-cols-2">
          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-4 text-lg font-semibold text-[#102A43]">
              Bill To
            </h2>
            <div className="space-y-2 text-sm text-gray-700">
              <p className="font-semibold text-gray-900">
                {invoice.billing_name || "No billing name"}
              </p>
              {invoice.billing_email && <p>{invoice.billing_email}</p>}
              {invoice.billing_phone && <p>{invoice.billing_phone}</p>}
              {invoice.billing_address && (
                <p className="whitespace-pre-line">{invoice.billing_address}</p>
              )}
            </div>
          </section>

          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-4 text-lg font-semibold text-[#102A43]">
              Invoice Information
            </h2>
            <dl className="grid grid-cols-2 gap-x-4 gap-y-3 text-sm">
              <dt className="text-gray-500">Invoice Date</dt>
              <dd className="text-right font-medium text-gray-900">
                {formatDate(invoice.invoice_date)}
              </dd>
              <dt className="text-gray-500">Due Date</dt>
              <dd className="text-right font-medium text-gray-900">
                {formatDate(invoice.due_date)}
              </dd>
              <dt className="text-gray-500">Source</dt>
              <dd className="text-right font-medium text-gray-900">
                {readable(invoice.source)}
              </dd>
              <dt className="text-gray-500">Document Type</dt>
              <dd className="text-right font-medium text-gray-900">
                {readable(invoice.document_type)}
              </dd>
            </dl>
            {property && (
              <div className="mt-5 border-t border-gray-100 pt-4">
                <p className="text-xs font-semibold uppercase tracking-wide text-gray-500">
                  Property
                </p>
                <p className="mt-1 font-medium text-gray-900">{property.name}</p>
                {propertyAddress && (
                  <p className="mt-1 text-sm text-gray-600">{propertyAddress}</p>
                )}
              </div>
            )}
          </section>
        </div>

        <section className="overflow-hidden rounded-xl border border-gray-200 bg-white shadow-sm">
          <div className="border-b border-gray-200 px-6 py-4">
            <h2 className="text-lg font-semibold text-[#102A43]">Line Items</h2>
          </div>
          {items.length === 0 ? (
            <p className="p-6 text-sm text-gray-500">
              No line items have been added.
            </p>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full min-w-[700px] text-left text-sm">
                <thead className="bg-gray-50 text-xs uppercase tracking-wide text-gray-500">
                  <tr>
                    <th className="px-6 py-3">Description</th>
                    <th className="px-4 py-3 text-right">Quantity</th>
                    <th className="px-4 py-3 text-right">Unit Price</th>
                    <th className="px-4 py-3 text-right">Tax</th>
                    <th className="px-6 py-3 text-right">Line Total</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-gray-100">
                  {items.map((item) => (
                    <tr key={item.id}>
                      <td className="px-6 py-4 font-medium text-gray-900">
                        {item.description}
                      </td>
                      <td className="px-4 py-4 text-right text-gray-700">
                        {Number(item.quantity).toLocaleString("en-US", {
                          maximumFractionDigits: 3,
                        })}
                      </td>
                      <td className="px-4 py-4 text-right text-gray-700">
                        {currency(item.unit_price)}
                      </td>
                      <td className="px-4 py-4 text-right text-gray-700">
                        {Number(item.tax_rate).toLocaleString("en-US") }%
                      </td>
                      <td className="px-6 py-4 text-right font-medium text-gray-900">
                        {currency(
                          Number(item.line_subtotal) + Number(item.tax_amount)
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}

          <div className="ml-auto max-w-sm space-y-2 border-t border-gray-200 p-6 text-sm">
            <div className="flex justify-between text-gray-600">
              <span>Subtotal</span>
              <span>{currency(invoice.subtotal)}</span>
            </div>
            <div className="flex justify-between text-gray-600">
              <span>Tax</span>
              <span>{currency(invoice.tax_total)}</span>
            </div>
            <div className="flex justify-between border-t border-gray-200 pt-3 text-base font-bold text-[#102A43]">
              <span>Invoice Total</span>
              <span>{currency(invoice.total_amount)}</span>
            </div>
          </div>
        </section>

        <div className="grid gap-6 lg:grid-cols-2">
          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-4 text-lg font-semibold text-[#102A43]">
              Payment History
            </h2>
            <div className="mb-4 grid grid-cols-2 gap-3">
              <div className="rounded-lg bg-gray-50 p-3">
                <p className="text-xs text-gray-500">Paid</p>
                <p className="mt-1 text-lg font-bold text-gray-900">
                  {currency(balance?.amount_paid ?? 0)}
                </p>
              </div>
              <div className="rounded-lg bg-gray-50 p-3">
                <p className="text-xs text-gray-500">Balance Due</p>
                <p className="mt-1 text-lg font-bold text-gray-900">
                  {currency(balance?.balance_due ?? invoice.total_amount)}
                </p>
              </div>
            </div>
            {payments.length === 0 ? (
              <p className="text-sm text-gray-500">No payments recorded yet.</p>
            ) : (
              <div className="divide-y divide-gray-100">
                {payments.map((payment) => (
                  <div key={payment.id} className="py-3 first:pt-0 last:pb-0">
                    <div className="flex flex-wrap justify-between gap-3">
                      <span className="font-semibold text-gray-900">
                        {currency(payment.amount)}
                      </span>
                      <span className="text-sm text-gray-500">
                        {formatDate(payment.payment_date)}
                      </span>
                    </div>
                    <p className="mt-1 text-sm text-gray-600">
                      {[payment.payment_method, payment.reference_number]
                        .filter(Boolean)
                        .join(" Â· ") || "Payment received"}
                    </p>
                    {payment.notes && (
                      <p className="mt-1 text-sm text-gray-500">{payment.notes}</p>
                    )}

                    {payment.status === "void" ? (
                      <div className="mt-2 rounded-lg bg-gray-50 p-3">
                        <p className="text-sm font-semibold text-gray-600">Voided</p>
                        {payment.void_reason && (
                          <p className="mt-1 text-sm text-gray-600">
                            Reason: {payment.void_reason}
                          </p>
                        )}
                      </div>
                    ) : (
                      <div className="mt-2">
                        {voidingPaymentId !== payment.id ? (
                          <button
                            type="button"
                            onClick={() => {
                              setVoidingPaymentId(payment.id);
                              setVoidReason("");
                              setVoidError("");
                            }}
                            className="text-sm font-semibold text-red-700 hover:underline"
                          >
                            Void Payment
                          </button>
                        ) : (
                          <div className="space-y-3 rounded-lg border border-red-200 bg-red-50 p-3">
                            <label className="block text-sm font-medium text-gray-700">
                              Reason for voiding
                              <textarea
                                value={voidReason}
                                onChange={(event) => setVoidReason(event.target.value)}
                                rows={3}
                                required
                                disabled={voidSaving}
                                placeholder="Explain why this payment is being voided..."
                                className="mt-1 w-full rounded-lg border border-gray-300 bg-white px-3 py-2 text-sm text-gray-900 focus:border-[#183b59] focus:outline-none"
                              />
                            </label>
                            {voidError && (
                              <p className="text-sm text-red-700">{voidError}</p>
                            )}
                            <div className="flex flex-wrap gap-2">
                              <button
                                type="button"
                                onClick={() => void handleVoidPayment()}
                                disabled={voidSaving || !voidReason.trim()}
                                className="rounded-lg bg-red-700 px-3 py-2 text-sm font-semibold text-white hover:bg-red-800 disabled:cursor-not-allowed disabled:opacity-50"
                              >
                                {voidSaving ? "Voiding..." : "Confirm Void"}
                              </button>
                              <button
                                type="button"
                                onClick={() => {
                                  setVoidingPaymentId("");
                                  setVoidReason("");
                                  setVoidError("");
                                }}
                                disabled={voidSaving}
                                className="rounded-lg border border-gray-300 bg-white px-3 py-2 text-sm font-semibold text-gray-700 hover:bg-gray-50 disabled:opacity-50"
                              >
                                Cancel
                              </button>
                            </div>
                          </div>
                        )}
                      </div>
                    )}
                  </div>
                ))}
              </div>
            )}

            {canRecordPayment && (
              <div className="mt-5 border-t border-gray-200 pt-5">
                {!showPaymentForm ? (
                  <button
                    type="button"
                    onClick={() => {
                      setPaymentError("");
                      setShowPaymentForm(true);
                    }}
                    className="rounded-lg bg-[#183b59] px-4 py-2 text-sm font-semibold text-white hover:bg-[#102A43]"
                  >
                    Record Payment
                  </button>
                ) : (
                  <form
                    onSubmit={(event) => {
                      event.preventDefault();
                      void handleRecordPayment();
                    }}
                    className="space-y-4"
                  >
                    <h3 className="text-base font-semibold text-[#102A43]">
                      Record a Payment
                    </h3>

                    <div className="grid gap-4 sm:grid-cols-2">
                      <div>
                        <label className="mb-1 block text-sm font-medium text-gray-700">
                          Amount *
                        </label>
                        <input
                          type="number"
                          min="0.01"
                          max={balanceDue.toFixed(2)}
                          step="0.01"
                          required
                          value={paymentAmount}
                          onChange={(event) => setPaymentAmount(event.target.value)}
                          placeholder="0.00"
                          className="w-full rounded-lg border border-gray-300 px-3 py-2 text-sm"
                        />
                        <p className="mt-1 text-xs text-gray-500">
                          Remaining balance: {currency(balanceDue)}
                        </p>
                      </div>

                      <div>
                        <label className="mb-1 block text-sm font-medium text-gray-700">
                          Payment Date *
                        </label>
                        <input
                          type="date"
                          required
                          value={paymentDate}
                          onChange={(event) => setPaymentDate(event.target.value)}
                          className="w-full rounded-lg border border-gray-300 px-3 py-2 text-sm"
                        />
                      </div>

                      <div>
                        <label className="mb-1 block text-sm font-medium text-gray-700">
                          Payment Method
                        </label>
                        <select
                          value={paymentMethod}
                          onChange={(event) => setPaymentMethod(event.target.value)}
                          className="w-full rounded-lg border border-gray-300 px-3 py-2 text-sm"
                        >
                          <option value="">Select method</option>
                          <option value="cash">Cash</option>
                          <option value="check">Check</option>
                          <option value="bank_transfer">Bank Transfer</option>
                          <option value="credit_card">Credit Card</option>
                          <option value="other">Other</option>
                        </select>
                      </div>

                      <div>
                        <label className="mb-1 block text-sm font-medium text-gray-700">
                          Reference Number
                        </label>
                        <input
                          type="text"
                          value={paymentReference}
                          onChange={(event) => setPaymentReference(event.target.value)}
                          placeholder="Check number or transaction ID"
                          className="w-full rounded-lg border border-gray-300 px-3 py-2 text-sm"
                        />
                      </div>
                    </div>

                    <div>
                      <label className="mb-1 block text-sm font-medium text-gray-700">
                        Notes
                      </label>
                      <textarea
                        value={paymentNotes}
                        onChange={(event) => setPaymentNotes(event.target.value)}
                        rows={2}
                        placeholder="Optional payment notes"
                        className="w-full rounded-lg border border-gray-300 px-3 py-2 text-sm"
                      />
                    </div>

                    {paymentError && (
                      <p className="rounded-lg border border-red-200 bg-red-50 p-3 text-sm text-red-700">
                        {paymentError}
                      </p>
                    )}

                    <div className="flex flex-wrap gap-3">
                      <button
                        type="submit"
                        disabled={paymentSaving}
                        className="rounded-lg bg-[#183b59] px-4 py-2 text-sm font-semibold text-white hover:bg-[#102A43] disabled:cursor-not-allowed disabled:opacity-60"
                      >
                        {paymentSaving ? "Saving Payment..." : "Save Payment"}
                      </button>
                      <button
                        type="button"
                        disabled={paymentSaving}
                        onClick={() => {
                          setShowPaymentForm(false);
                          setPaymentError("");
                        }}
                        className="rounded-lg border border-gray-300 px-4 py-2 text-sm font-semibold text-gray-700 hover:bg-gray-50 disabled:opacity-60"
                      >
                        Cancel
                      </button>
                    </div>
                  </form>
                )}
              </div>
            )}
          </section>

          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-4 text-lg font-semibold text-[#102A43]">
              Invoice Activity
            </h2>
            {activity.length === 0 ? (
              <p className="text-sm text-gray-500">No activity recorded yet.</p>
            ) : (
              <div className="space-y-4">
                {activity.map((entry) => (
                  <div key={entry.id} className="border-l-2 border-gray-200 pl-4">
                    <p className="text-sm font-semibold text-gray-900">
                      {entry.description || readable(entry.activity_type)}
                    </p>
                    <p className="mt-1 text-xs text-gray-500">
                      {formatDateTime(entry.created_at)}
                    </p>
                  </div>
                ))}
              </div>
            )}
          </section>
        </div>

        {(invoice.notes || invoice.internal_notes) && (
          <section className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-3 text-lg font-semibold text-[#102A43]">
              Notes
            </h2>
            {invoice.notes && (
              <p className="whitespace-pre-line text-sm text-gray-700">
                {invoice.notes}
              </p>
            )}
            {invoice.internal_notes && (
              <div className="mt-4 border-t border-gray-100 pt-4">
                <p className="mb-1 text-xs font-semibold uppercase tracking-wide text-gray-500">
                  Internal Notes
                </p>
                <p className="whitespace-pre-line text-sm text-gray-700">
                  {invoice.internal_notes}
                </p>
              </div>
            )}
          </section>
        )}
      </div>
    </AppLayout>
  );
}
