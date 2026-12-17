"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { supabase } from "@/lib/supabase";
import { useAuth } from "@/contexts/AuthContext";
import AppLayout from "@/components/AppLayout";

type Invoice = {
  id: string;
  invoice_number: string;
  billing_name: string | null;
  invoice_date: string;
  due_date: string | null;
  status: string;
  total_amount: number;
  amount_paid: number;
  amount_credited: number;
  balance_due: number;
  is_past_due: boolean;
};

const currency = (value: number) =>
  new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
  }).format(value);

const formatDate = (value: string | null) => {
  if (!value) return "—";

  const date = new Date(`${value}T00:00:00`);

  return date.toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
  });
};

function getStatusLabel(invoice: Invoice) {
  if (invoice.is_past_due && invoice.balance_due > 0) {
    return "Overdue";
  }

  return invoice.status.replaceAll("_", " ");
}

function getStatusClasses(invoice: Invoice) {
  if (invoice.is_past_due && invoice.balance_due > 0) {
    return "bg-red-50 text-red-700";
  }

  switch (invoice.status) {
    case "paid":
      return "bg-green-50 text-green-700";
    case "partially_paid":
      return "bg-amber-50 text-amber-700";
    case "sent":
      return "bg-blue-50 text-blue-700";
    case "approved":
      return "bg-indigo-50 text-indigo-700";
    case "void":
      return "bg-gray-100 text-gray-500";
    default:
      return "bg-gray-100 text-gray-700";
  }
}

export default function InvoicesPage() {
  const { user, role, loading } = useAuth();
  const router = useRouter();

  const [invoices, setInvoices] = useState<Invoice[]>([]);
  const [loadingInvoices, setLoadingInvoices] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState("all");

  useEffect(() => {
    if (loading) return;

    if (!user) {
      router.replace("/login");
      return;
    }

    if (role === "Client") {
      router.replace("/client-portal");
      return;
    }

    if (role !== "Admin") {
      setError("You do not have permission to view invoices.");
      setLoadingInvoices(false);
      return;
    }

    const currentUser = user;

    let cancelled = false;

    async function loadInvoices() {
      setLoadingInvoices(true);
      setError(null);

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id")
        .eq("id", currentUser.id)
        .single();

      if (profileError || !profile?.organization_id) {
        if (!cancelled) {
          setError(
            profileError?.message ||
              "Your account is not connected to an organization."
          );
          setLoadingInvoices(false);
        }
        return;
      }

      const organizationId = profile.organization_id;

      const [invoiceResult, balanceResult] = await Promise.all([
        supabase
          .from("invoices")
          .select(
            "id, invoice_number, billing_name, invoice_date, due_date, status, total_amount"
          )
          .eq("organization_id", organizationId)
          .eq("direction", "customer")
          .order("invoice_date", { ascending: false }),

        supabase
          .from("invoice_balances")
          .select(
            "invoice_id, amount_paid, amount_credited, balance_due, is_past_due"
          )
          .eq("organization_id", organizationId)
          .eq("direction", "customer"),
      ]);

      if (invoiceResult.error || balanceResult.error) {
        if (!cancelled) {
          setError(
            invoiceResult.error?.message ||
              balanceResult.error?.message ||
              "Unable to load invoices."
          );
          setLoadingInvoices(false);
        }
        return;
      }

      const balancesByInvoice = new Map(
        (balanceResult.data ?? []).map((balance) => [
          balance.invoice_id,
          balance,
        ])
      );

      const rows: Invoice[] = (invoiceResult.data ?? []).map((invoice) => {
        const balance = balancesByInvoice.get(invoice.id);

        return {
          id: invoice.id,
          invoice_number: invoice.invoice_number,
          billing_name: invoice.billing_name,
          invoice_date: invoice.invoice_date,
          due_date: invoice.due_date,
          status: invoice.status,
          total_amount: Number(invoice.total_amount ?? 0),
          amount_paid: Number(balance?.amount_paid ?? 0),
          amount_credited: Number(balance?.amount_credited ?? 0),
          balance_due: Number(balance?.balance_due ?? 0),
          is_past_due: balance?.is_past_due ?? false,
        };
      });

      if (!cancelled) {
        setInvoices(rows);
        setLoadingInvoices(false);
      }
    }

    loadInvoices();

    return () => {
      cancelled = true;
    };
  }, [user, role, loading, router]);

  const filteredInvoices = invoices.filter((invoice) => {
    const searchText = search.trim().toLowerCase();

    const matchesSearch =
      !searchText ||
      invoice.invoice_number.toLowerCase().includes(searchText) ||
      (invoice.billing_name ?? "").toLowerCase().includes(searchText);

    const matchesStatus =
      statusFilter === "all" ||
      (statusFilter === "overdue"
        ? invoice.is_past_due && invoice.balance_due > 0
        : invoice.status === statusFilter);

    return matchesSearch && matchesStatus;
  });

  const outstandingBalance = invoices.reduce((total, invoice) => {
    const isOpen =
      ["sent", "partially_paid", "overdue"].includes(invoice.status) ||
      invoice.is_past_due;

    return total + (isOpen ? invoice.balance_due : 0);
  }, 0);

  const overdueBalance = invoices.reduce(
    (total, invoice) =>
      total +
      (invoice.is_past_due && invoice.balance_due > 0
        ? invoice.balance_due
        : 0),
    0
  );

  const paidInvoiceCount = invoices.filter(
    (invoice) => invoice.status === "paid"
  ).length;

  if (loading || loadingInvoices) {
    return (
      <div className="flex min-h-screen items-center justify-center text-gray-600">
        Loading invoices...
      </div>
    );
  }

  return (
    <AppLayout>
      <div className="mx-auto max-w-7xl">
        <header className="mb-8 flex flex-wrap items-start justify-between gap-4">
          <div>
            <p className="text-sm font-semibold uppercase tracking-[0.2em] text-blue-700">
              Financial Management
            </p>

            <h1 className="mt-2 text-4xl font-bold tracking-tight text-[#102A43]">
              Invoices
            </h1>

            <p className="mt-2 text-base text-gray-500">
              Manage customer invoices, payments, and outstanding balances.
            </p>
          </div>

          <button
            type="button"
            onClick={() => router.push("/invoices/new")}
            className="rounded-lg bg-[#102A43] px-5 py-3 text-sm font-semibold text-white shadow-sm hover:bg-[#183b59]"
          >
            + New Invoice
          </button>
        </header>

        {error && (
          <div className="mb-6 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {error}
          </div>
        )}

        {!error && (
          <>
            <section className="mb-8 grid gap-5 md:grid-cols-3">
              <div className="rounded-2xl border border-gray-200 bg-white p-6 shadow-sm">
                <p className="text-sm font-medium text-gray-500">
                  Outstanding Balance
                </p>
                <p className="mt-3 text-3xl font-bold text-[#102A43]">
                  {currency(outstandingBalance)}
                </p>
                <p className="mt-2 text-sm text-gray-400">
                  Sent and unpaid customer invoices
                </p>
              </div>

              <div className="rounded-2xl border border-gray-200 bg-white p-6 shadow-sm">
                <p className="text-sm font-medium text-gray-500">
                  Past-Due Balance
                </p>
                <p className="mt-3 text-3xl font-bold text-red-600">
                  {currency(overdueBalance)}
                </p>
                <p className="mt-2 text-sm text-gray-400">
                  Invoices past their due date
                </p>
              </div>

              <div className="rounded-2xl border border-gray-200 bg-white p-6 shadow-sm">
                <p className="text-sm font-medium text-gray-500">
                  Paid Invoices
                </p>
                <p className="mt-3 text-3xl font-bold text-green-700">
                  {paidInvoiceCount}
                </p>
                <p className="mt-2 text-sm text-gray-400">
                  Fully paid customer invoices
                </p>
              </div>
            </section>

            <section className="overflow-hidden rounded-2xl border border-gray-200 bg-white shadow-sm">
              <div className="flex flex-col gap-4 border-b border-gray-100 p-6 md:flex-row md:items-center md:justify-between">
                <div>
                  <h2 className="text-xl font-bold text-[#102A43]">
                    Customer Invoices
                  </h2>
                  <p className="mt-1 text-sm text-gray-500">
                    {filteredInvoices.length} of {invoices.length} invoices
                  </p>
                </div>

                <div className="flex flex-col gap-3 sm:flex-row">
                  <input
                    type="search"
                    value={search}
                    onChange={(event) => setSearch(event.target.value)}
                    placeholder="Search invoice or customer..."
                    className="w-full rounded-xl border border-gray-300 px-4 py-2.5 text-sm outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100 sm:w-64"
                  />

                  <select
                    value={statusFilter}
                    onChange={(event) => setStatusFilter(event.target.value)}
                    className="rounded-xl border border-gray-300 bg-white px-4 py-2.5 text-sm outline-none focus:border-blue-500 focus:ring-2 focus:ring-blue-100"
                  >
                    <option value="all">All statuses</option>
                    <option value="draft">Draft</option>
                    <option value="approved">Approved</option>
                    <option value="sent">Sent</option>
                    <option value="partially_paid">Partially paid</option>
                    <option value="paid">Paid</option>
                    <option value="overdue">Overdue</option>
                    <option value="void">Void</option>
                  </select>
                </div>
              </div>

              {filteredInvoices.length === 0 ? (
                <div className="px-6 py-16 text-center">
                  <h3 className="text-lg font-semibold text-[#102A43]">
                    {invoices.length === 0
                      ? "No customer invoices yet"
                      : "No matching invoices"}
                  </h3>
                  <p className="mt-2 text-sm text-gray-500">
                    {invoices.length === 0
                      ? "Customer invoices will appear here once they have been created."
                      : "Try changing your search or status filter."}
                  </p>
                </div>
              ) : (
                <div className="overflow-x-auto">
                  <table className="w-full min-w-[950px] text-left text-sm">
                    <thead className="bg-gray-50 text-xs uppercase tracking-wide text-gray-500">
                      <tr>
                        <th className="px-6 py-4 font-semibold">Invoice</th>
                        <th className="px-6 py-4 font-semibold">Customer</th>
                        <th className="px-6 py-4 font-semibold">Invoice Date</th>
                        <th className="px-6 py-4 font-semibold">Due Date</th>
                        <th className="px-6 py-4 font-semibold">Status</th>
                        <th className="px-6 py-4 text-right font-semibold">
                          Total
                        </th>
                        <th className="px-6 py-4 text-right font-semibold">
                          Paid
                        </th>
                        <th className="px-6 py-4 text-right font-semibold">
                          Balance Due
                        </th>
                      </tr>
                    </thead>

                    <tbody className="divide-y divide-gray-100">
                      {filteredInvoices.map((invoice) => (
                        <tr
                          key={invoice.id}
                          className="transition-colors hover:bg-gray-50"
                        >
                          <td className="whitespace-nowrap px-6 py-4 font-semibold text-[#102A43]">
                            <button type="button" onClick={() => router.push(`/invoices/${invoice.id}`)} className="text-left hover:underline">{invoice.invoice_number}</button>
                          </td>
                          <td className="px-6 py-4 text-gray-700">
                            {invoice.billing_name || "—"}
                          </td>
                          <td className="whitespace-nowrap px-6 py-4 text-gray-600">
                            {formatDate(invoice.invoice_date)}
                          </td>
                          <td className="whitespace-nowrap px-6 py-4 text-gray-600">
                            {formatDate(invoice.due_date)}
                          </td>
                          <td className="px-6 py-4">
                            <span
                              className={`inline-flex rounded-full px-3 py-1 text-xs font-semibold capitalize ${getStatusClasses(invoice)}`}
                            >
                              {getStatusLabel(invoice)}
                            </span>
                          </td>
                          <td className="whitespace-nowrap px-6 py-4 text-right text-gray-700">
                            {currency(invoice.total_amount)}
                          </td>
                          <td className="whitespace-nowrap px-6 py-4 text-right text-gray-700">
                            {currency(invoice.amount_paid)}
                          </td>
                          <td className="whitespace-nowrap px-6 py-4 text-right font-semibold text-[#102A43]">
                            {currency(invoice.balance_due)}
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              )}
            </section>
          </>
        )}
      </div>
    </AppLayout>
  );
}