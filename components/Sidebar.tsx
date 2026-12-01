"use client";

import { useRouter } from "next/navigation";

export default function Sidebar() {
  const router = useRouter();

  return (
    <aside className="w-64 min-h-screen bg-white border-r p-6">
      <div className="mb-8">
        <h1 className="text-2xl font-bold">PropertyCare Pal</h1>

        <p className="text-sm text-gray-500 mt-1">
          Connecting Properties,
          <br />
          People & Services
        </p>
      </div>

      <nav className="space-y-2">
        <div
          onClick={() => router.push("/")}
          className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer"
        >
          Dashboard
        </div>

        <div className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer">
          Properties
        </div>

        <div className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer">
          Assets
        </div>

        <div className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer">
          Work Orders
        </div>

        <div
          onClick={() => router.push("/inspections")}
          className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer"
        >
          Inspections
        </div>

        <div
          onClick={() => router.push("/inspection-templates")}
          className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer"
        >
          Inspection Packages
        </div>

        <div className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer">
          Service Catalog
        </div>

        <div className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer">
          Vendors
        </div>

        <div className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer">
          Reports
        </div>

        <div className="px-4 py-3 rounded-lg hover:bg-gray-100 cursor-pointer">
          Settings
        </div>
      </nav>
    </aside>
  );
}