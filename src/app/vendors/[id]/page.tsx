
"use client";

import { useEffect, useState } from "react";
import { useParams, useRouter } from "next/navigation";
import { supabase } from "@/lib/supabase";
import { useAuth } from "@/contexts/AuthContext";
import AppLayout from "@/components/AppLayout";

type Vendor = {
  id: string;
  company_name: string;
  contact_name: string | null;
  phone: string | null;
  email: string | null;
  website: string | null;
  address: string | null;
  service_categories: string[];
  notes: string | null;
  status: string;
};

type Property = {
  id: string;
  name: string;
  address: string | null;
};

type WorkOrder = {
  id: string;
  property_id: string;
  title: string;
  description: string | null;
  status: string;
  priority: string | null;
  due_date: string | null;
  completed_at: string | null;
  estimated_cost: number | null;
  actual_cost: number | null;
};

const availableCategories = [
  "HVAC",
  "Plumbing",
  "Electrical",
  "Landscaping",
  "Pool Service",
  "Cleaning",
  "Pest Control",
  "Roofing",
  "Window Cleaning",
  "General Maintenance",
  "Other",
];

export default function VendorDetailsPage() {
  const router = useRouter();
  const params = useParams();
  const vendorId = params.id as string;
  const { user, role, loading } = useAuth();

  const [vendor, setVendor] = useState<Vendor | null>(null);
  const [properties, setProperties] = useState<Property[]>([]);
  
  const [workOrders, setWorkOrders] = useState<WorkOrder[]>([]);
  const [organizationId, setOrganizationId] = useState<string | null>(null);

  const [loadingData, setLoadingData] = useState(true);
  const [saving, setSaving] = useState(false);
  const [editing, setEditing] = useState(false);
  const [errorMessage, setErrorMessage] = useState("");

  const [companyName, setCompanyName] = useState("");
  const [contactName, setContactName] = useState("");
  const [phone, setPhone] = useState("");
  const [email, setEmail] = useState("");
  const [website, setWebsite] = useState("");
  const [address, setAddress] = useState("");
  const [notes, setNotes] = useState("");
  const [status, setStatus] = useState("active");
  const [serviceCategories, setServiceCategories] = useState<string[]>([]);
  const [selectedProperties, setSelectedProperties] = useState<string[]>([]);

  useEffect(() => {
    if (!loading && !user) {
      router.replace("/login");
    } else if (!loading && role === "Client") {
      router.replace("/client-portal");
    }
  }, [loading, user, role, router]);

  useEffect(() => {
    async function loadDetails() {
      if (loading) return;

      if (!user || role !== "Admin") {
        setLoadingData(false);
        return;
      }

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id")
        .eq("id", user.id)
        .single();

      if (profileError || !profile?.organization_id) {
        setErrorMessage("Unable to identify your organization.");
        setLoadingData(false);
        return;
      }

      const orgId = profile.organization_id;
      setOrganizationId(orgId);

      const { data: vendorData, error: vendorError } = await supabase
        .from("vendors")
        .select("*")
        .eq("id", vendorId)
        .eq("organization_id", orgId)
        .single();

      if (vendorError || !vendorData) {
        setErrorMessage("Unable to find this vendor.");
        setLoadingData(false);
        return;
      }

      const currentVendor = vendorData as Vendor;
      setVendor(currentVendor);

      setCompanyName(currentVendor.company_name);
      setContactName(currentVendor.contact_name || "");
      setPhone(currentVendor.phone || "");
      setEmail(currentVendor.email || "");
      setWebsite(currentVendor.website || "");
      setAddress(currentVendor.address || "");
      setNotes(currentVendor.notes || "");
      setStatus(currentVendor.status || "active");
      setServiceCategories(currentVendor.service_categories || []);

      const { data: assignmentData, error: assignmentError } =
        await supabase
          .from("vendor_properties")
          .select("property_id")
          .eq("vendor_id", vendorId)
          .eq("organization_id", orgId);

      if (assignmentError) {
        setErrorMessage(assignmentError.message);
        setLoadingData(false);
        return;
      }

      const propertyIds = (assignmentData || []).map(
        (item) => item.property_id
      );

      setSelectedProperties(propertyIds);

      const { data: propertyData, error: propertyError } = await supabase
        .from("properties")
        .select("id, name, address")
        .eq("organization_id", orgId)
        .order("name");

      if (propertyError) {
        setErrorMessage(propertyError.message);
        setLoadingData(false);
        return;
      }

      setProperties(propertyData || []);

      const { data: vendorWorkOrders, error: vendorWorkOrderError } =
        await supabase
          .from("work_order_vendors")
          .select("work_order_id")
          .eq("vendor_id", vendorId)
          .eq("organization_id", orgId);

      if (vendorWorkOrderError) {
        setErrorMessage(vendorWorkOrderError.message);
        setLoadingData(false);
        return;
      }

      const workOrderIds = (vendorWorkOrders || []).map(
        (item) => item.work_order_id
      );

      if (workOrderIds.length > 0) {
        const { data: workOrderData, error: workOrderError } =
          await supabase
            .from("work_orders")
            .select(
              "id, property_id, title, description, status, priority, due_date, completed_at, estimated_cost, actual_cost"
            )
            .eq("organization_id", orgId)
            .in("id", workOrderIds)
            .order("created_at", { ascending: false });

        if (workOrderError) {
          setErrorMessage(workOrderError.message);
        } else {
          setWorkOrders(workOrderData || []);
        }
      }

      setLoadingData(false);
    }

    loadDetails();
  }, [user, role, loading, vendorId]);

  function toggleCategory(category: string) {
    setServiceCategories((current) =>
      current.includes(category)
        ? current.filter((item) => item !== category)
        : [...current, category]
    );
  }

  function toggleProperty(propertyId: string) {
    setSelectedProperties((current) =>
      current.includes(propertyId)
        ? current.filter((id) => id !== propertyId)
        : [...current, propertyId]
    );
  }

  async function saveVendor() {
    if (!vendor || !organizationId || !companyName.trim()) {
      setErrorMessage("Please enter a company name.");
      return;
    }

    setSaving(true);
    setErrorMessage("");

    const { error: updateError } = await supabase
      .from("vendors")
      .update({
        company_name: companyName.trim(),
        contact_name: contactName.trim() || null,
        phone: phone.trim() || null,
        email: email.trim() || null,
        website: website.trim() || null,
        address: address.trim() || null,
        notes: notes.trim() || null,
        status,
        service_categories: serviceCategories,
        updated_at: new Date().toISOString(),
      })
      .eq("id", vendor.id)
      .eq("organization_id", organizationId);

    if (updateError) {
      setErrorMessage(updateError.message);
      setSaving(false);
      return;
    }

    const currentPropertyIds = properties.length
      ? (await supabase
          .from("vendor_properties")
          .select("property_id")
          .eq("vendor_id", vendor.id)
          .eq("organization_id", organizationId)).data?.map(
          (item) => item.property_id
        ) || []
      : [];

    const propertiesToRemove = currentPropertyIds.filter(
      (id) => !selectedProperties.includes(id)
    );

    const propertiesToAdd = selectedProperties.filter(
      (id) => !currentPropertyIds.includes(id)
    );

    if (propertiesToRemove.length > 0) {
      const { error } = await supabase
        .from("vendor_properties")
        .delete()
        .eq("vendor_id", vendor.id)
        .eq("organization_id", organizationId)
        .in("property_id", propertiesToRemove);

      if (error) {
        setErrorMessage(error.message);
        setSaving(false);
        return;
      }
    }

    if (propertiesToAdd.length > 0) {
      const { error } = await supabase.from("vendor_properties").insert(
        propertiesToAdd.map((propertyId) => ({
          organization_id: organizationId,
          vendor_id: vendor.id,
          property_id: propertyId,
        }))
      );

      if (error) {
        setErrorMessage(error.message);
        setSaving(false);
        return;
      }
    }

    setVendor({
      ...vendor,
      company_name: companyName.trim(),
      contact_name: contactName.trim() || null,
      phone: phone.trim() || null,
      email: email.trim() || null,
      website: website.trim() || null,
      address: address.trim() || null,
      notes: notes.trim() || null,
      status,
      service_categories: serviceCategories,
    });

    setSelectedProperties([...selectedProperties]);
    setEditing(false);
    setSaving(false);
  }

  async function deleteVendor() {
    if (!vendor || !organizationId) return;

    const confirmed = window.confirm(
      `Are you sure you want to delete ${vendor.company_name}?\n\n` +
        "Its property assignments will be removed. Historical work orders will be preserved, but their link to this vendor will be cleared."
    );

    if (!confirmed) return;

    setSaving(true);
    setErrorMessage("");

    const { error: unlinkError } = await supabase
      .from("work_order_vendors")
      .update({ vendor_id: null })
      .eq("vendor_id", vendor.id)
      .eq("organization_id", organizationId);

    if (unlinkError) {
      setErrorMessage("Unable to preserve work order history: " + unlinkError.message);
      setSaving(false);
      return;
    }

    const { error: assignmentError } = await supabase
      .from("vendor_properties")
      .delete()
      .eq("vendor_id", vendor.id)
      .eq("organization_id", organizationId);

    if (assignmentError) {
      setErrorMessage(assignmentError.message);
      setSaving(false);
      return;
    }

    const { error: deleteError } = await supabase
      .from("vendors")
      .delete()
      .eq("id", vendor.id)
      .eq("organization_id", organizationId);

    if (deleteError) {
      setErrorMessage(deleteError.message);
      setSaving(false);
      return;
    }

    router.push("/vendors");
  }

  if (loading || (user && role === null)) {
    return (
      <div className="flex min-h-screen items-center justify-center">
        Loading vendor details...
      </div>
    );
  }

  if (!user || role !== "Admin") return null;

  if (loadingData) {
    return (
      <AppLayout>
        <div className="p-8 text-center text-gray-500">
          Loading vendor details...
        </div>
      </AppLayout>
    );
  }

  if (!vendor) {
    return (
      <AppLayout>
        <div className="mx-auto max-w-4xl p-8">
          <p className="text-red-600">
            {errorMessage || "Vendor not found."}
          </p>
          <button
            onClick={() => router.push("/vendors")}
            className="mt-4 rounded-xl bg-[#102A43] px-5 py-3 text-white"
          >
            Back to Vendors
          </button>
        </div>
      </AppLayout>
    );
  }

  const propertyName = (propertyId: string) =>
    properties.find((property) => property.id === propertyId)?.name ||
    "Property not found";

  return (
    <AppLayout>
      <div className="mx-auto max-w-7xl space-y-6">
        <button
          onClick={() => router.push("/vendors")}
          className="text-sm font-semibold text-blue-700 hover:underline"
        >
          ← Back to Vendors
        </button>

        <div className="flex flex-col justify-between gap-4 sm:flex-row sm:items-center">
          <div>
            <p className="text-sm font-semibold uppercase tracking-widest text-blue-700">
              Service Network
            </p>
            <h1 className="mt-2 text-3xl font-bold text-[#102A43]">
              {vendor.company_name}
            </h1>
            <p className="mt-1 text-sm text-gray-500">
              Vendor Details and Management
            </p>
          </div>

          <div className="flex flex-wrap gap-3">
            <button
              onClick={() => setEditing(!editing)}
              className="rounded-xl border border-gray-200 px-5 py-3 text-sm font-semibold text-gray-700 hover:bg-gray-50"
            >
              {editing ? "Cancel Editing" : "Edit Vendor"}
            </button>
            <button
              onClick={deleteVendor}
              disabled={saving}
              className="rounded-xl bg-red-600 px-5 py-3 text-sm font-semibold text-white hover:bg-red-700 disabled:opacity-60"
            >
              Delete Vendor
            </button>
          </div>
        </div>

        {errorMessage && (
          <div className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {errorMessage}
          </div>
        )}

        {editing ? (
          <section className="rounded-2xl border border-gray-200 bg-white p-6 shadow-sm">
            <h2 className="mb-5 text-xl font-semibold text-gray-900">
              Edit Vendor Information
            </h2>

            <div className="grid gap-5 md:grid-cols-2">
              {[
                ["Company Name", companyName, setCompanyName],
                ["Contact Name", contactName, setContactName],
                ["Phone", phone, setPhone],
                ["Email", email, setEmail],
                ["Website", website, setWebsite],
                ["Business Address", address, setAddress],
              ].map(([label, value, setter]) => (
                <div key={label as string}>
                  <label className="mb-2 block text-sm font-medium text-gray-700">
                    {label as string}
                  </label>
                  <input
                    value={value as string}
                    onChange={(e) =>
                      (setter as (value: string) => void)(e.target.value)
                    }
                    className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm"
                  />
                </div>
              ))}
            </div>

            <div className="mt-6">
              <label className="mb-2 block text-sm font-medium text-gray-700">
                Status
              </label>
              <select
                value={status}
                onChange={(e) => setStatus(e.target.value)}
                className="rounded-xl border border-gray-200 px-4 py-3 text-sm"
              >
                <option value="active">Active</option>
                <option value="inactive">Inactive</option>
              </select>
            </div>

            <div className="mt-6">
              <h3 className="mb-3 text-sm font-semibold text-gray-800">
                Service Categories
              </h3>
              <div className="flex flex-wrap gap-2">
                {availableCategories.map((category) => (
                  <label
                    key={category}
                    className={`cursor-pointer rounded-full border px-3 py-2 text-sm ${
                      serviceCategories.includes(category)
                        ? "border-blue-700 bg-blue-50 text-blue-800"
                        : "border-gray-200 text-gray-600"
                    }`}
                  >
                    <input
                      type="checkbox"
                      className="sr-only"
                      checked={serviceCategories.includes(category)}
                      onChange={() => toggleCategory(category)}
                    />
                    {category}
                  </label>
                ))}
              </div>
            </div>

            <div className="mt-6">
              <h3 className="mb-3 text-sm font-semibold text-gray-800">
                Assigned Properties
              </h3>
              <div className="grid gap-3 rounded-xl border border-gray-200 p-4 sm:grid-cols-2">
                {properties.map((property) => (
                  <label
                    key={property.id}
                    className="flex cursor-pointer items-start gap-3 text-sm"
                  >
                    <input
                      type="checkbox"
                      checked={selectedProperties.includes(property.id)}
                      onChange={() => toggleProperty(property.id)}
                      className="mt-1"
                    />
                    <span>
                      <span className="block font-medium">
                        {property.name}
                      </span>
                      {property.address && (
                        <span className="text-xs text-gray-500">
                          {property.address}
                        </span>
                      )}
                    </span>
                  </label>
                ))}
              </div>
            </div>

            <div className="mt-6">
              <label className="mb-2 block text-sm font-medium text-gray-700">
                Notes
              </label>
              <textarea
                rows={4}
                value={notes}
                onChange={(e) => setNotes(e.target.value)}
                className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm"
              />
            </div>

            <div className="mt-6 flex justify-end">
              <button
                onClick={saveVendor}
                disabled={saving}
                className="rounded-xl bg-[#102A43] px-6 py-3 text-sm font-semibold text-white hover:bg-blue-800 disabled:opacity-60"
              >
                {saving ? "Saving..." : "Save Changes"}
              </button>
            </div>
          </section>
        ) : (
          <>
            <section className="grid gap-5 md:grid-cols-2">
              <div className="rounded-2xl border border-gray-200 bg-white p-6 shadow-sm">
                <div className="flex items-center justify-between">
                  <h2 className="text-lg font-semibold text-gray-900">
                    Contact Information
                  </h2>
                  <span className="rounded-full bg-green-50 px-3 py-1 text-xs font-semibold text-green-700">
                    {vendor.status || "Active"}
                  </span>
                </div>

                <div className="mt-5 space-y-3 text-sm text-gray-600">
                  <p><strong>Contact:</strong> {vendor.contact_name || "Not provided"}</p>
                  <p><strong>Phone:</strong> {vendor.phone || "Not provided"}</p>
                  <p><strong>Email:</strong> {vendor.email || "Not provided"}</p>
                  <p><strong>Website:</strong> {vendor.website || "Not provided"}</p>
                  <p><strong>Address:</strong> {vendor.address || "Not provided"}</p>
                </div>

                <h3 className="mt-6 text-sm font-semibold text-gray-800">
                  Service Categories
                </h3>
                <div className="mt-3 flex flex-wrap gap-2">
                  {(vendor.service_categories || []).map((category) => (
                    <span
                      key={category}
                      className="rounded-full bg-blue-50 px-3 py-1 text-xs font-medium text-blue-700"
                    >
                      {category}
                    </span>
                  ))}
                  {vendor.service_categories?.length === 0 && (
                    <span className="text-sm text-gray-500">None selected</span>
                  )}
                </div>

                <h3 className="mt-6 text-sm font-semibold text-gray-800">
                  Notes
                </h3>
                <p className="mt-2 whitespace-pre-wrap text-sm text-gray-600">
                  {vendor.notes || "No notes recorded."}
                </p>
              </div>

              <div className="rounded-2xl border border-gray-200 bg-white p-6 shadow-sm">
                <div className="flex items-center justify-between">
                  <h2 className="text-lg font-semibold text-gray-900">
                    Assigned Properties
                  </h2>
                  <span className="rounded-full bg-blue-50 px-3 py-1 text-sm font-semibold text-blue-700">
                    {selectedProperties.length}
                  </span>
                </div>

                <div className="mt-5 space-y-3">
                  {selectedProperties.length === 0 ? (
                    <p className="text-sm text-gray-500">
                      No properties assigned.
                    </p>
                  ) : (
                    selectedProperties.map((propertyId) => {
                      const property = properties.find(
                        (item) => item.id === propertyId
                      );

                      return (
                        <div
                          key={propertyId}
                          className="rounded-xl border border-gray-100 bg-gray-50 p-4"
                        >
                          <p className="font-semibold text-gray-800">
                            {propertyName(propertyId)}
                          </p>
                          {property?.address && (
                            <p className="mt-1 text-xs text-gray-500">
                              {property.address}
                            </p>
                          )}
                        </div>
                      );
                    })
                  )}
                </div>
              </div>
            </section>

            <section className="rounded-2xl border border-gray-200 bg-white p-6 shadow-sm">
              <div className="flex flex-col justify-between gap-2 sm:flex-row sm:items-center">
                <h2 className="text-xl font-semibold text-gray-900">
                  Work Order History
                </h2>
                <span className="text-sm text-gray-500">
                  {workOrders.length} work order(s)
                </span>
              </div>

              {workOrders.length === 0 ? (
                <p className="mt-5 text-sm text-gray-500">
                  No work orders are currently linked to this vendor.
                </p>
              ) : (
                <div className="mt-5 space-y-3">
                  {workOrders.map((workOrder) => (
                    <div
                      key={workOrder.id}
                      className="rounded-xl border border-gray-100 p-4"
                    >
                      <div className="flex flex-col justify-between gap-2 sm:flex-row">
                        <div>
                          <h3 className="font-semibold text-gray-900">
                            {workOrder.title}
                          </h3>
                          <p className="mt-1 text-sm text-gray-500">
                            {propertyName(workOrder.property_id)}
                          </p>
                        </div>
                        <span className="h-fit rounded-full bg-blue-50 px-3 py-1 text-xs font-semibold text-blue-700">
                          {workOrder.status}
                        </span>
                      </div>

                      {workOrder.description && (
                        <p className="mt-3 text-sm text-gray-600">
                          {workOrder.description}
                        </p>
                      )}

                      <div className="mt-3 flex flex-wrap gap-x-5 gap-y-2 text-xs text-gray-500">
                        {workOrder.priority && (
                          <span>Priority: {workOrder.priority}</span>
                        )}
                        {workOrder.due_date && (
                          <span>
                            Due: {new Date(workOrder.due_date).toLocaleDateString()}
                          </span>
                        )}
                        {workOrder.completed_at && (
                          <span>
                            Completed: {new Date(workOrder.completed_at).toLocaleDateString()}
                          </span>
                        )}
                        {workOrder.actual_cost !== null && (
                          <span>
                            Actual Cost: ${Number(workOrder.actual_cost).toFixed(2)}
                          </span>
                        )}
                        {workOrder.estimated_cost !== null && (
                          <span>
                            Estimated Cost: ${Number(workOrder.estimated_cost).toFixed(2)}
                          </span>
                        )}
                      </div>
                    </div>
                  ))}
                </div>
              )}
            </section>
          </>
        )}
      </div>
    </AppLayout>
  );
}
