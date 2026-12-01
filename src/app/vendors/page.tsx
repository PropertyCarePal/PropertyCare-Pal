
"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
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

export default function VendorsPage() {
  const router = useRouter();
  const { user, role, loading } = useAuth();

  const [vendors, setVendors] = useState<Vendor[]>([]);
  const [properties, setProperties] = useState<Property[]>([]); 
  const [vendorPropertyIds, setVendorPropertyIds] = useState<
  Record<string, string[]>
>({});
  const [organizationId, setOrganizationId] = useState<string | null>(null);

  const [loadingVendors, setLoadingVendors] = useState(true);
  const [showForm, setShowForm] = useState(false);
  const [saving, setSaving] = useState(false);
  const [search, setSearch] = useState("");
  const [selectedCategory, setSelectedCategory] = useState(""); 

  const [companyName, setCompanyName] = useState("");
  const [contactName, setContactName] = useState("");
  const [phone, setPhone] = useState("");
  const [email, setEmail] = useState("");
  const [website, setWebsite] = useState("");
  const [address, setAddress] = useState("");
  const [notes, setNotes] = useState("");
  const [selectedProperties, setSelectedProperties] = useState<string[]>([]);
  const [serviceCategories, setServiceCategories] = useState<string[]>([]);

  const [errorMessage, setErrorMessage] = useState("");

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

  useEffect(() => {
    if (!loading && !user) {
      router.replace("/login");
    } else if (!loading && role === "Client") {
      router.replace("/client-portal");
    }
  }, [loading, user, role, router]);

  async function loadVendors(orgId: string) {
    const { data: vendorData, error: vendorError } = await supabase
      .from("vendors")
      .select("*")
      .eq("organization_id", orgId)
      .order("company_name");

    if (vendorError) {
      console.error("VENDOR ERROR:", vendorError.message);
      setErrorMessage(vendorError.message);
      setLoadingVendors(false);
      return;
    }

    setVendors(vendorData || []);
    const { data: assignmentData, error: assignmentError } = await supabase
  .from("vendor_properties")
  .select("vendor_id, property_id")
  .eq("organization_id", orgId);

if (assignmentError) {
  console.error("VENDOR PROPERTY ERROR:", assignmentError.message);
  setErrorMessage(assignmentError.message);
  setVendorPropertyIds({});
} else {
  const assignments: Record<string, string[]> = {};

  (assignmentData || []).forEach((assignment) => {
    if (!assignments[assignment.vendor_id]) {
      assignments[assignment.vendor_id] = [];
    }

    assignments[assignment.vendor_id].push(assignment.property_id);
  });

  setVendorPropertyIds(assignments);
}
    setLoadingVendors(false);
  }

  useEffect(() => {
    async function loadPageData() {
      if (loading) return;

      if (!user || role !== "Admin") {
        setLoadingVendors(false);
        return;
      }

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id")
        .eq("id", user.id)
        .single();

      if (profileError || !profile?.organization_id) {
        console.error("PROFILE ERROR:", profileError?.message);
        setErrorMessage("Unable to identify your organization.");
        setLoadingVendors(false);
        return;
      }

      const orgId = profile.organization_id;
      setOrganizationId(orgId);

      const { data: propertyData, error: propertyError } = await supabase
        .from("properties")
        .select("id, name, address")
        .eq("organization_id", orgId)
        .order("name");

      if (propertyError) {
        console.error("PROPERTY ERROR:", propertyError.message);
        setErrorMessage(propertyError.message);
      } else {
        setProperties(propertyData || []);
      }

      await loadVendors(orgId);
    }

    loadPageData();
  }, [user, role, loading]);

  function toggleProperty(propertyId: string) {
    setSelectedProperties((current) =>
      current.includes(propertyId)
        ? current.filter((id) => id !== propertyId)
        : [...current, propertyId]
    );
  }

  function toggleCategory(category: string) {
    setServiceCategories((current) =>
      current.includes(category)
        ? current.filter((item) => item !== category)
        : [...current, category]
    );
  }

  function resetForm() {
    setCompanyName("");
    setContactName("");
    setPhone("");
    setEmail("");
    setWebsite("");
    setAddress("");
    setNotes("");
    setSelectedProperties([]);
    setServiceCategories([]);
    setErrorMessage("");
  }

  async function addVendor() {
    if (!user || !organizationId) return;

    if (!companyName.trim()) {
      setErrorMessage("Please enter a company name.");
      return;
    }

    setSaving(true);
    setErrorMessage("");

    const { data: newVendor, error: insertError } = await supabase
      .from("vendors")
      .insert({
        organization_id: organizationId,
        company_name: companyName.trim(),
        contact_name: contactName.trim() || null,
        phone: phone.trim() || null,
        email: email.trim() || null,
        website: website.trim() || null,
        address: address.trim() || null,
        notes: notes.trim() || null,
        service_categories: serviceCategories,
        status: "active",
      })
      .select()
      .single();

    if (insertError || !newVendor) {
      console.error("VENDOR INSERT ERROR:", insertError);
      setErrorMessage(insertError?.message || "Unable to save vendor.");
      setSaving(false);
      return;
    }

    if (selectedProperties.length > 0) {
      const assignments = selectedProperties.map((propertyId) => ({
        organization_id: organizationId,
        vendor_id: newVendor.id,
        property_id: propertyId,
      }));

      const { error: assignmentError } = await supabase
        .from("vendor_properties")
        .insert(assignments);

      if (assignmentError) {
        console.error("PROPERTY ASSIGNMENT ERROR:", assignmentError);
        setErrorMessage(
          "The vendor was saved, but property assignments could not be saved: " +
            assignmentError.message
        );
        setSaving(false);
        await loadVendors(organizationId);
        return;
      }
    }

    resetForm();
    setShowForm(false);
    setSaving(false);
    await loadVendors(organizationId);
  }

  const filteredVendors = vendors.filter((vendor) => {
    const searchText = search.toLowerCase();
  
    const matchesVendor =
      vendor.company_name.toLowerCase().includes(searchText) ||
      (vendor.contact_name || "").toLowerCase().includes(searchText) ||
      (vendor.email || "").toLowerCase().includes(searchText) ||
      (vendor.service_categories || []).some((category) =>
        category.toLowerCase().includes(searchText)
      );
  
    const assignedPropertyIds = vendorPropertyIds[vendor.id] || [];
  
    const matchesProperty = assignedPropertyIds.some((propertyId) => {
      const property = properties.find((item) => item.id === propertyId);
  
      return property?.name.toLowerCase().includes(searchText);
    });
  
    const matchesCategory =
      !selectedCategory ||
      (vendor.service_categories || []).includes(selectedCategory);
  
    return (matchesVendor || matchesProperty) && matchesCategory;
  });
  
   
  if (loading || (user && role === null)) {
    return (
      <div className="flex min-h-screen items-center justify-center">
        Loading vendor management...
      </div>
    );
  }

  if (!user || role !== "Admin") {
    return null;
  }

  return (
    <AppLayout>
      <div className="mx-auto max-w-7xl">
        <header className="mb-8">
          <div className="flex flex-col justify-between gap-5 sm:flex-row sm:items-center">
            <div>
              <p className="text-sm font-semibold uppercase tracking-[0.2em] text-blue-700">
                Service Network
              </p>

              <h1 className="mt-2 text-4xl font-bold tracking-tight text-[#102A43]">
                Vendors
              </h1>

              <p className="mt-2 text-base text-gray-500">
                Manage your service providers, contact information, and
                property assignments.
              </p>
            </div>

            <button
              type="button"
              onClick={() => {
                setErrorMessage("");
                setShowForm(!showForm);
              }}
              className="shrink-0 rounded-xl bg-[#102A43] px-5 py-3 text-sm font-semibold text-white shadow-sm transition-all hover:bg-blue-800"
            >
              {showForm ? "Close Form" : "+ Add Vendor"}
            </button>
          </div>
        </header>

        {errorMessage && (
          <div className="mb-6 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {errorMessage}
          </div>
        )}

        {showForm && (
          <section className="mb-8 overflow-hidden rounded-2xl border border-gray-200 bg-white shadow-sm">
            <div className="border-b border-gray-100 bg-gray-50 px-6 py-5">
              <h2 className="text-xl font-semibold text-gray-900">
                Add New Vendor
              </h2>
              <p className="mt-1 text-sm text-gray-500">
                Enter vendor details and select the properties they service.
              </p>
            </div>

            <div className="p-6">
              <div className="grid gap-5 md:grid-cols-2">
                <div>
                  <label className="mb-2 block text-sm font-medium text-gray-700">
                    Company Name *
                  </label>
                  <input
                    value={companyName}
                    onChange={(e) => setCompanyName(e.target.value)}
                    placeholder="Enter company name"
                    className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
                  />
                </div>

                <div>
                  <label className="mb-2 block text-sm font-medium text-gray-700">
                    Contact Name
                  </label>
                  <input
                    value={contactName}
                    onChange={(e) => setContactName(e.target.value)}
                    placeholder="Enter contact name"
                    className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
                  />
                </div>

                <div>
                  <label className="mb-2 block text-sm font-medium text-gray-700">
                    Phone
                  </label>
                  <input
                    value={phone}
                    onChange={(e) => setPhone(e.target.value)}
                    placeholder="Enter phone number"
                    className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
                  />
                </div>

                <div>
                  <label className="mb-2 block text-sm font-medium text-gray-700">
                    Email
                  </label>
                  <input
                    type="email"
                    value={email}
                    onChange={(e) => setEmail(e.target.value)}
                    placeholder="Enter email address"
                    className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
                  />
                </div>

                <div>
                  <label className="mb-2 block text-sm font-medium text-gray-700">
                    Website
                  </label>
                  <input
                    value={website}
                    onChange={(e) => setWebsite(e.target.value)}
                    placeholder="Enter website"
                    className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
                  />
                </div>

                <div>
                  <label className="mb-2 block text-sm font-medium text-gray-700">
                    Business Address
                  </label>
                  <input
                    value={address}
                    onChange={(e) => setAddress(e.target.value)}
                    placeholder="Enter business address"
                    className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
                  />
                </div>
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
                          : "border-gray-200 bg-white text-gray-600"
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
                  Assign Properties
                </h3>

                {properties.length === 0 ? (
                  <p className="text-sm text-gray-500">
                    No properties are available to assign.
                  </p>
                ) : (
                  <div className="grid gap-3 rounded-xl border border-gray-200 p-4 sm:grid-cols-2">
                    {properties.map((property) => (
                      <label
                        key={property.id}
                        className="flex cursor-pointer items-start gap-3 text-sm text-gray-700"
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
                )}
              </div>

              <div className="mt-6">
                <label className="mb-2 block text-sm font-medium text-gray-700">
                  Notes
                </label>
                <textarea
                  value={notes}
                  onChange={(e) => setNotes(e.target.value)}
                  rows={3}
                  placeholder="Additional vendor notes..."
                  className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
                />
              </div>

              <div className="mt-6 flex justify-end gap-3 border-t border-gray-100 pt-5">
                <button
                  type="button"
                  onClick={() => {
                    resetForm();
                    setShowForm(false);
                  }}
                  className="rounded-xl border border-gray-200 px-5 py-3 text-sm font-semibold text-gray-700 hover:bg-gray-50"
                >
                  Cancel
                </button>

                <button
                  type="button"
                  onClick={addVendor}
                  disabled={saving}
                  className="rounded-xl bg-[#102A43] px-5 py-3 text-sm font-semibold text-white hover:bg-blue-800 disabled:opacity-60"
                >
                  {saving ? "Saving..." : "Save Vendor"}
                </button>
              </div>
            </div>
          </section>
        )}

    
<section className="mb-6 rounded-2xl border border-gray-200 bg-white p-5 shadow-sm">
  <div className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
    <div>
      <p className="text-sm text-gray-500">Total Vendors</p>
      <p className="text-3xl font-bold text-[#102A43]">
        {vendors.length}
      </p>
    </div>

    <div className="w-full sm:max-w-md">
      <input
        value={search}
        onChange={(e) => setSearch(e.target.value)}
        placeholder="Search vendors, contacts, or services..."
        className="w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
      />

      <select
        value={selectedCategory}
        onChange={(e) => setSelectedCategory(e.target.value)}
        className="mt-3 w-full rounded-xl border border-gray-200 bg-gray-50 px-4 py-3 text-sm outline-none focus:border-blue-400 focus:bg-white"
      >
        <option value="">All Service Categories</option>

        {availableCategories.map((category) => (
          <option key={category} value={category}>
            {category}
          </option>
        ))}
      </select>
    </div>
  </div>
</section>

        {loadingVendors ? (
          <div className="rounded-2xl border border-gray-200 bg-white p-8 text-center text-gray-500">
            Loading vendors...
          </div>
        ) : filteredVendors.length === 0 ? (
          <div className="rounded-2xl border border-gray-200 bg-white p-8 text-center shadow-sm">
            <h2 className="font-semibold text-gray-900">
              {search ? "No matching vendors found" : "No vendors found"}
            </h2>
            <p className="mt-2 text-sm text-gray-500">
              {search
                ? "Try another search term."
                : "Add your first vendor to begin building your service directory."}
            </p>
          </div>
        ) : (
          <div className="grid gap-5 md:grid-cols-2 lg:grid-cols-3">
            {filteredVendors.map((vendor) => (
             <article
             key={vendor.id}
             role="button"
             tabIndex={0}
             aria-label={`View ${vendor.company_name} details`}
             onClick={() => router.push(`/vendors/${vendor.id}`)}
             onKeyDown={(event) => {
               if (event.key === "Enter" || event.key === " ") {
                 event.preventDefault();
                 router.push(`/vendors/${vendor.id}`);
               }
             }}
             className="cursor-pointer rounded-2xl border border-gray-200 bg-white p-6 text-left shadow-sm transition hover:-translate-y-1 hover:shadow-md focus:outline-none focus:ring-2 focus:ring-blue-500"
           >
                <div className="flex items-start justify-between gap-3">
                  <div className="flex h-12 w-12 items-center justify-center rounded-xl bg-blue-50 text-blue-700">
                    <svg
                      xmlns="http://www.w3.org/2000/svg"
                      viewBox="0 0 24 24"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="1.8"
                      className="h-6 w-6"
                    >
                      <path d="M3 21h18" />
                      <path d="M5 21V7l8-4v18" />
                      <path d="M19 21V11l-6-4" />
                      <path d="M8 9h2M8 13h2M8 17h2M15 13h1M15 17h1" />
                    </svg>
                  </div>

                  <span
                    className={`rounded-full px-2.5 py-1 text-xs font-semibold ${
                      vendor.status?.toLowerCase() === "active"
                        ? "bg-green-50 text-green-700"
                        : "bg-gray-100 text-gray-600"
                    }`}
                  >
                    {vendor.status || "Active"}
                  </span>
                </div>

                <h2 className="mt-4 text-lg font-semibold text-gray-900">
                  {vendor.company_name}
                </h2>
                <div className="mt-3 rounded-xl bg-gray-50 p-3">
  <p className="text-sm font-semibold text-gray-800">
    Properties Assigned:{" "}
    {(vendorPropertyIds[vendor.id] || []).length}
  </p>

  {(vendorPropertyIds[vendor.id] || []).length > 0 ? (
    <div className="mt-2 space-y-1">
      {(vendorPropertyIds[vendor.id] || []).map((propertyId) => {
        const property = properties.find(
          (item) => item.id === propertyId
        );

        return property ? (
          <p
            key={propertyId}
            className="text-sm text-gray-600"
          >
            • {property.name}
          </p>
        ) : null;
      })}
    </div>
  ) : (
    <p className="mt-1 text-sm text-gray-500">
      No properties assigned
    </p>
  )}
</div>
                {vendor.contact_name && (
                  <p className="mt-1 text-sm text-gray-500">
                    Contact: {vendor.contact_name}
                  </p>
                )}

                <div className="mt-4 space-y-2 text-sm text-gray-600">
                  {vendor.phone && <p>Phone: {vendor.phone}</p>}
                  {vendor.email && <p className="break-all">Email: {vendor.email}</p>}
                  {vendor.website && (
                    <p className="break-all">Website: {vendor.website}</p>
                  )}
                </div>

                <div className="mt-4 flex flex-wrap gap-2">
                  {(vendor.service_categories || []).map((category) => (
                    <span
                      key={category}
                      className="rounded-full bg-blue-50 px-2.5 py-1 text-xs font-medium text-blue-700"
                    >
                      {category}
                    </span>
                  ))}
                </div>
              </article>
            ))}
          </div>
        )}
      </div>
    </AppLayout>
  );
}
