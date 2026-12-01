
"use client";

import { useEffect, useMemo, useState } from "react";
import { supabase } from "@/lib/supabase";
import { useAuth } from "@/contexts/AuthContext";
import ClientSidebar from "@/components/ClientSidebar";
import { jsPDF } from "jspdf";
import autoTable from "jspdf-autotable";
type WorkOrder = {
  id: string;
  property_id: string;
  title: string;
  status: string | null;
  due_date: string | null;
  completed_at: string | null;
  actual_cost: number | null;
  estimated_cost: number | null;
};

type WorkOrderVendor = {
  work_order_id: string;
  company_name: string | null;
};

type Property = {
  id: string;
  name: string;
};

export default function ClientReportsPage() {
  const { user, loading: authLoading } = useAuth();

  const [workOrders, setWorkOrders] = useState<WorkOrder[]>([]);
  const [vendors, setVendors] = useState<WorkOrderVendor[]>([]);
  const [properties, setProperties] = useState<Property[]>([]);
  const [loading, setLoading] = useState(true);
  const [errorMessage, setErrorMessage] = useState("");
  const [expandedVendor, setExpandedVendor] = useState<string | null>(null);

  useEffect(() => {
    if (authLoading) return;

    if (!user) {
      setLoading(false);
      return;
    }

    async function loadReports() {
        if (!user) return;
          try {
        setLoading(true);
        setErrorMessage("");

        // Get properties assigned to this client.
        const { data: clientProperties, error: clientError } =
          await supabase
            .from("client_properties")
            .select("property_id")
            .eq("profile_id", user.id);

        if (clientError) throw clientError;

        const propertyIds =
          clientProperties?.map((item) => item.property_id) ?? [];

        if (propertyIds.length === 0) {
          setProperties([]);
          setWorkOrders([]);
          setVendors([]);
          return;
        }

        // Get the client's property names.
        const { data: propertyData, error: propertyError } =
          await supabase
            .from("properties")
            .select("id, name")
            .in("id", propertyIds);

        if (propertyError) throw propertyError;

        setProperties(propertyData ?? []);

        // Get work orders belonging to the client's properties.
        const { data: workOrderData, error: workOrderError } =
          await supabase
            .from("work_orders")
            .select(
              "id, property_id, title, status, due_date, completed_at, actual_cost, estimated_cost"
            )
            .in("property_id", propertyIds)
            .order("created_at", { ascending: false });

        if (workOrderError) throw workOrderError;

        const orders = (workOrderData ?? []) as WorkOrder[];
        setWorkOrders(orders);

        // Get vendor names associated with those work orders.
        if (orders.length > 0) {
          const { data: vendorData, error: vendorError } =
            await supabase
              .from("work_order_vendors")
              .select("work_order_id, company_name")
              .in(
                "work_order_id",
                orders.map((order) => order.id)
              );

          if (vendorError) throw vendorError;

          setVendors(vendorData ?? []);
        } else {
          setVendors([]);
        }
      } catch (error) {
        console.error("CLIENT REPORTS ERROR:", error);
        setErrorMessage("Unable to load your property reports.");
      } finally {
        setLoading(false);
      }
    }

    loadReports();
  }, [user, authLoading]);

  const reportData = useMemo(() => {
    const completed = workOrders.filter(
      (order) => order.status?.toLowerCase() === "completed"
    );

    const open = workOrders.filter((order) => {
      const status = order.status?.toLowerCase();
      return status !== "completed" && status !== "cancelled";
    });

    const completedActual = completed
      .filter((order) => order.actual_cost !== null)
      .reduce((total, order) => total + Number(order.actual_cost), 0);

    const openActual = open
      .filter((order) => order.actual_cost !== null)
      .reduce((total, order) => total + Number(order.actual_cost), 0);

    const openEstimates = open
      .filter((order) => order.estimated_cost !== null)
      .reduce((total, order) => total + Number(order.estimated_cost), 0);

    const completedMissingCost = completed.filter(
      (order) => order.actual_cost === null
    ).length;

    const monthlyTotals = new Map<string, number>();

    completed.forEach((order) => {
      if (order.actual_cost === null || !order.completed_at) return;

      const date = new Date(order.completed_at);
      const monthKey = `${date.getFullYear()}-${String(
        date.getMonth() + 1
      ).padStart(2, "0")}`;

      monthlyTotals.set(
        monthKey,
        (monthlyTotals.get(monthKey) ?? 0) + Number(order.actual_cost)
      );
    });

    const monthly = Array.from(monthlyTotals.entries())
      .sort((a, b) => b[0].localeCompare(a[0]))
      .slice(0, 12);

    return {
      completed,
      open,
      completedActual,
      openActual,
      openEstimates,
      completedMissingCost,
      monthly,
    };
  }, [workOrders]);

  const vendorMap = useMemo(
    () =>
      new Map(
        vendors.map((vendor) => [
          vendor.work_order_id,
          vendor.company_name || "Vendor not specified",
        ])
      ),
    [vendors]
  );

  const propertyMap = useMemo(
    () => new Map(properties.map((property) => [property.id, property.name])),
    [properties]
  );
  const vendorReport = useMemo(() => {
    const orderMap = new Map(
      workOrders.map((order) => [order.id, order])
    );
  
    const totals = new Map<
      string,
      {
        completedCount: number;
        completedActual: number;
        openCount: number;
        openEstimates: number;
      }
    >();
  
    vendors.forEach((vendor) => {
      const order = orderMap.get(vendor.work_order_id);
      if (!order) return;
  
      const vendorName = vendor.company_name || "Vendor not specified";
  
      if (!totals.has(vendorName)) {
        totals.set(vendorName, {
          completedCount: 0,
          completedActual: 0,
          openCount: 0,
          openEstimates: 0,
        });
      }
  
      const summary = totals.get(vendorName)!;
      const status = order.status?.toLowerCase();
  
      if (status === "completed") {
        summary.completedCount += 1;
  
        if (order.actual_cost !== null) {
          summary.completedActual += Number(order.actual_cost);
        }
      } else if (status !== "cancelled") {
        summary.openCount += 1;
  
        if (order.estimated_cost !== null) {
          summary.openEstimates += Number(order.estimated_cost);
        }
      }
    });
  
    return Array.from(totals.entries()).sort((a, b) =>
      a[0].localeCompare(b[0])
    );
  }, [vendors, workOrders]);

  const formatCurrency = (amount: number) =>
    new Intl.NumberFormat("en-US", {
      style: "currency",
      currency: "USD",
    }).format(amount);

  const formatDate = (value: string | null) => {
    if (!value) return "—";
    return new Date(value + (value.length === 10 ? "T00:00:00" : "")).toLocaleDateString();
  };

  const formatMonth = (monthKey: string) => {
    const [year, month] = monthKey.split("-");
    return new Date(Number(year), Number(month) - 1, 1).toLocaleDateString(
      "en-US",
      { month: "long", year: "numeric" }
    );
  };
  const downloadFinancialReport = () => {
    const doc = new jsPDF();
    const report = reportData;

    doc.setFontSize(18);
    doc.text("Property Financial Report", 14, 20);

    doc.setFontSize(10);
    doc.text(`Generated: ${new Date().toLocaleDateString()}`, 14, 28);

    doc.setFontSize(12);
    doc.text("Financial Overview", 14, 40);

    autoTable(doc, {
      startY: 46,
      head: [["Category", "Amount"]],
      body: [
        ["Completed Work - Actual Costs", formatCurrency(report.completedActual)],
        ["Open Work - Actual Costs", formatCurrency(report.openActual)],
        ["Open Work - Estimates", formatCurrency(report.openEstimates)],
        ["Completed Work Missing Actual Cost", String(report.completedMissingCost)],
      ],
    });

    const monthlyStartY = (doc as any).lastAutoTable.finalY + 12;

    doc.setFontSize(12);
    doc.text("Monthly Completed Work Spending", 14, monthlyStartY);
    
    autoTable(doc, {
      startY: monthlyStartY + 6,
      head: [["Month", "Completed Actual Costs"]],
      body: report.monthly.map(([month, amount]) => [
        formatMonth(month),
        formatCurrency(amount),
      ]),
    });

    autoTable(doc, {
      startY: (doc as any).lastAutoTable.finalY + 12,
      head: [["Work Order", "Property", "Vendor", "Status", "Actual Cost", "Estimate"]],
      body: workOrders.map((order) => [
        order.title,
        propertyMap.get(order.property_id) || "Property",
        vendorMap.get(order.id) || "Vendor not specified",
        order.status || "—",
        order.actual_cost === null ? "—" : formatCurrency(Number(order.actual_cost)),
        order.estimated_cost === null ? "—" : formatCurrency(Number(order.estimated_cost)),
      ]),
      styles: { fontSize: 7 },
    });

    doc.save("Property-Financial-Report.pdf");
  };

  const downloadVendorReport = () => {
    const doc = new jsPDF();

    doc.setFontSize(18);
    doc.text("Vendor Report", 14, 20);

    doc.setFontSize(10);
    doc.text(`Generated: ${new Date().toLocaleDateString()}`, 14, 28);

    autoTable(doc, {
      startY: 36,
      head: [[
        "Vendor",
        "Completed Jobs",
        "Completed Actual Costs",
        "Open Jobs",
        "Open Estimates",
      ]],
      body: vendorReport.map(([vendorName, totals]) => [
        vendorName,
        String(totals.completedCount),
        formatCurrency(totals.completedActual),
        String(totals.openCount),
        formatCurrency(totals.openEstimates),
      ]),
      styles: { fontSize: 8 },
    });

    autoTable(doc, {
      startY: (doc as any).lastAutoTable.finalY + 12,
      head: [["Vendor", "Work Order", "Property", "Status", "Completed", "Actual Cost", "Estimate"]],
      body: workOrders
        .filter((order) => order.status?.toLowerCase() !== "cancelled")
        .map((order) => [
          vendorMap.get(order.id) || "Vendor not specified",
          order.title,
          propertyMap.get(order.property_id) || "Property",
          order.status || "—",
          formatDate(order.completed_at),
          order.actual_cost === null ? "—" : formatCurrency(Number(order.actual_cost)),
          order.estimated_cost === null ? "—" : formatCurrency(Number(order.estimated_cost)),
        ]),
      styles: { fontSize: 7 },
    });

    doc.save("Vendor-Report.pdf");
  };
  return (
    <div className="flex min-h-screen bg-slate-50">
      <ClientSidebar />

      <main className="min-w-0 flex-1 overflow-x-hidden">
        <div className="mx-auto max-w-7xl px-6 py-8 lg:px-8">
          <div className="mb-8">
            <h1 className="text-3xl font-bold tracking-tight text-slate-900">
              Property Reports
            </h1>
            <p className="mt-2 text-sm text-slate-500">
              Review property maintenance costs, work orders, and spending
              history.
            </p>
          </div>

          {loading ? (
            <div className="rounded-2xl border border-slate-200 bg-white p-8 text-center">
              <p className="text-sm text-slate-500">
                Loading your property reports...
              </p>
            </div>
          ) : errorMessage ? (
            <div className="rounded-2xl border border-red-200 bg-red-50 p-6">
              <p className="text-sm font-medium text-red-700">
                {errorMessage}
              </p>
            </div>
          ) : !user ? (
            <div className="rounded-2xl border border-slate-200 bg-white p-8 text-center">
              <p className="text-sm text-slate-600">
                Please sign in to view your property reports.
              </p>
            </div>
          ) : properties.length === 0 ? (
            <div className="rounded-2xl border border-slate-200 bg-white p-10 text-center">
              <h2 className="text-lg font-semibold text-slate-900">
                No Property Assigned
              </h2>
              <p className="mt-2 text-sm text-slate-500">
                No properties are currently assigned to your account.
              </p>
            </div>
          ) : (
            <>
            <div className="mb-6 flex flex-wrap gap-3">
  <button
    type="button"
    onClick={downloadFinancialReport}
    className="rounded-lg bg-slate-900 px-4 py-2.5 text-sm font-medium text-white hover:bg-slate-700"
  >
    Download Financial Report
  </button>

  <button
    type="button"
    onClick={downloadVendorReport}
    className="rounded-lg bg-amber-600 px-4 py-2.5 text-sm font-medium text-white hover:bg-amber-700"
  >
    Download Vendor Report
  </button>
</div>
              {/* Financial overview */}
              <section className="mb-8">
                <h2 className="mb-4 text-lg font-semibold text-slate-900">
                  Financial Overview
                </h2>

                <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
                  <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
                    <p className="text-sm font-medium text-slate-500">
                      Completed Actual Costs
                    </p>
                    <p className="mt-3 text-2xl font-bold text-slate-900">
                      {formatCurrency(reportData.completedActual)}
                    </p>
                    <p className="mt-2 text-xs text-slate-400">
                      Recorded costs for completed work
                    </p>
                  </div>

                  <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
                    <p className="text-sm font-medium text-slate-500">
                      Open Work Actual Costs
                    </p>
                    <p className="mt-3 text-2xl font-bold text-slate-900">
                      {formatCurrency(reportData.openActual)}
                    </p>
                    <p className="mt-2 text-xs text-slate-400">
                      Actual costs recorded on open work
                    </p>
                  </div>

                  <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
                    <p className="text-sm font-medium text-slate-500">
                      Open Work Estimates
                    </p>
                    <p className="mt-3 text-2xl font-bold text-amber-700">
                      {formatCurrency(reportData.openEstimates)}
                    </p>
                    <p className="mt-2 text-xs text-slate-400">
                      Estimates, not confirmed spending
                    </p>
                  </div>

                  <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
                    <p className="text-sm font-medium text-slate-500">
                      Completed Jobs Missing Cost
                    </p>
                    <p className="mt-3 text-2xl font-bold text-slate-900">
                      {reportData.completedMissingCost}
                    </p>
                    <p className="mt-2 text-xs text-slate-400">
                      Completed work orders without an actual cost
                    </p>
                  </div>
                </div>
              </section>

              {/* Monthly spending */}
              <section className="mb-8 rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
                <h2 className="text-lg font-semibold text-slate-900">
                  Monthly Completed Work Spending
                </h2>
                <p className="mt-1 text-sm text-slate-500">
                  Based on recorded actual costs and completion dates.
                </p>

                {reportData.monthly.length === 0 ? (
                  <p className="mt-6 text-sm text-slate-500">
                    No completed work orders with recorded costs and completion
                    dates are available yet.
                  </p>
                ) : (
                  <div className="mt-5 divide-y divide-slate-100">
                    {reportData.monthly.map(([month, amount]) => (
                      <div
                        key={month}
                        className="flex items-center justify-between gap-4 py-3"
                      >
                        <span className="text-sm text-slate-600">
                          {formatMonth(month)}
                        </span>
                        <span className="text-sm font-semibold text-slate-900">
                          {formatCurrency(amount)}
                        </span>
                      </div>
                    ))}
                  </div>
                )}
              </section>
{/* Vendor report */}
<section className="mb-8 rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
  <h2 className="text-lg font-semibold text-slate-900">
    Vendor Report
  </h2>
  <p className="mt-1 text-sm text-slate-500">
    Work orders and recorded costs associated with each vendor.
  </p>

  {vendorReport.length === 0 ? (
    <p className="mt-6 text-sm text-slate-500">
      No vendor information is currently available for your work orders.
    </p>
  ) : (
    <div className="mt-5 overflow-x-auto">
      <table className="w-full min-w-[700px] text-left text-sm">
        <thead>
          <tr className="border-b border-slate-200 text-xs uppercase tracking-wide text-slate-400">
            <th className="pb-3 pr-4">Vendor</th>
            <th className="pb-3 pr-4">Completed Jobs</th>
            <th className="pb-3 pr-4">Completed Actual Costs</th>
            <th className="pb-3 pr-4">Open Jobs</th>
            <th className="pb-3">Open Estimates</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-slate-100">
          {vendorReport.map(([vendorName, summary]) => (
            <tr key={vendorName}>
             <td className="py-4 pr-4">
  <button
    type="button"
    onClick={() =>
      setExpandedVendor(
        expandedVendor === vendorName ? null : vendorName
      )
    }
    className="font-medium text-blue-700 hover:text-blue-900 hover:underline"
  >
    {vendorName}
  </button>
</td>
              <td className="py-4 pr-4 text-slate-600">
                {summary.completedCount}
              </td>
              <td className="py-4 pr-4 font-medium text-slate-900">
                {formatCurrency(summary.completedActual)}
              </td>
              <td className="py-4 pr-4 text-slate-600">
                {summary.openCount}
              </td>
              <td className="py-4 text-amber-700">
                {formatCurrency(summary.openEstimates)}
              </td>
            </tr>
          ))}
        </tbody>
        </table>
    </div>
  )}

  {expandedVendor && (
    <div className="mt-6 rounded-xl border border-blue-100 bg-blue-50/40 p-5">
      <div className="mb-4 flex items-center justify-between">
        <h3 className="font-semibold text-slate-900">
          Work Orders — {expandedVendor}
        </h3>
        <button
          type="button"
          onClick={() => setExpandedVendor(null)}
          className="text-sm font-medium text-blue-700 hover:underline"
        >
          Close
        </button>
      </div>

      {workOrders.filter(
        (order) =>
          vendorMap.get(order.id) === expandedVendor
      ).length === 0 ? (
        <p className="text-sm text-slate-500">
          No work orders found for this vendor.
        </p>
      ) : (
        <div className="overflow-x-auto">
          <table className="w-full min-w-[650px] text-left text-sm">
            <thead>
              <tr className="border-b border-slate-200 text-xs uppercase tracking-wide text-slate-400">
                <th className="pb-3 pr-4">Work Order</th>
                <th className="pb-3 pr-4">Property</th>
                <th className="pb-3 pr-4">Status</th>
                <th className="pb-3 pr-4">Completed Date</th>
                <th className="pb-3 pr-4">Actual Cost</th>
                <th className="pb-3">Estimate</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-100">
              {workOrders
                .filter(
                  (order) =>
                    vendorMap.get(order.id) === expandedVendor
                )
                .map((order) => (
                  <tr key={order.id}>
                    <td className="py-3 pr-4 font-medium text-slate-900">
                      {order.title}
                    </td>
                    <td className="py-3 pr-4 text-slate-600">
                      {propertyMap.get(order.property_id) ?? "Property"}
                    </td>
                    <td className="py-3 pr-4 text-slate-600">
                      {order.status ?? "—"}
                    </td>
                    <td className="py-3 pr-4 text-slate-600">
                      {order.completed_at
                        ? new Date(order.completed_at).toLocaleDateString()
                        : "—"}
                    </td>
                    <td className="py-3 pr-4 text-slate-900">
                      {order.actual_cost === null
                        ? "—"
                        : formatCurrency(Number(order.actual_cost))}
                    </td>
                    <td className="py-3 text-slate-600">
                      {order.estimated_cost === null
                        ? "—"
                        : formatCurrency(Number(order.estimated_cost))}
                    </td>
                  </tr>
                ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  )}
</section>
              {/* Work order details */}
              <section className="mb-8 rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
                <h2 className="text-lg font-semibold text-slate-900">
                  Work Order Cost Details
                </h2>
                <p className="mt-1 text-sm text-slate-500">
                  Actual costs and estimates are shown separately.
                </p>

                {workOrders.length === 0 ? (
                  <p className="mt-6 text-sm text-slate-500">
                    No work orders were found for your property.
                  </p>
                ) : (
                  <div className="mt-5 overflow-x-auto">
                    <table className="w-full min-w-[760px] text-left text-sm">
                      <thead>
                        <tr className="border-b border-slate-200 text-xs uppercase tracking-wide text-slate-400">
                          <th className="pb-3 pr-4">Work Order</th>
                          <th className="pb-3 pr-4">Property</th>
                          <th className="pb-3 pr-4">Vendor</th>
                          <th className="pb-3 pr-4">Status</th>
                          <th className="pb-3 pr-4">Actual Cost</th>
                          <th className="pb-3">Estimate</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-slate-100">
                        {workOrders.map((order) => (
                          <tr key={order.id}>
                            <td className="py-4 pr-4 font-medium text-slate-900">
                              {order.title}
                            </td>
                            <td className="py-4 pr-4 text-slate-600">
                              {propertyMap.get(order.property_id) ?? "Property"}
                            </td>
                            <td className="py-4 pr-4 text-slate-600">
                              {vendorMap.get(order.id) ?? "—"}
                            </td>
                            <td className="py-4 pr-4 text-slate-600">
                              {order.status ?? "—"}
                            </td>
                            <td className="py-4 pr-4 font-medium text-slate-900">
                              {order.actual_cost === null
                                ? "—"
                                : formatCurrency(Number(order.actual_cost))}
                            </td>
                            <td className="py-4 text-slate-600">
                              {order.estimated_cost === null
                                ? "—"
                                : formatCurrency(Number(order.estimated_cost))}
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                )}
              </section>

              <p className="text-xs leading-5 text-slate-400">
                These reports reflect costs and estimates recorded in
                PropertyCare Pal. Actual costs do not necessarily indicate
                payment. Estimates are not confirmed expenses.
              </p>
            </>
          )}
        </div>
      </main>
    </div>
  );
}
