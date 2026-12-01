"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { getSupabaseClient } from "@/lib/supabase";
import AppLayout from "@/components/AppLayout";
import { useAuth } from "@/contexts/AuthContext";

type Inspection = {
  id: string;
  property_id: string;
  scheduled_date: string;
  completed_at: string | null;
  status: string;
  notes: string | null;
  property: {
    name: string;
    address: string | null;
    city: string | null;
    state: string | null;
    zip_code: string | null;
  } | null;
};

type Property = {
  id: string;
  name: string;
};

type InspectionTemplate = {
  id: string;
  name: string;
  package_type: string | null;
  monthly_price: number | null;
  visits_per_month: number;
};

type Inspector = {
  id: string;
  full_name: string | null;
  role: string | null;
};

type TemplateItemSnapshot = {
  id: string;
  name: string;
  description: string | null;
  category: string | null;
  sort_order: number | null;
};

type ScheduleType = "one_time" | "recurring";
type FrequencyType = "weekly" | "monthly" | "custom";
type GenerationWindowDays = 1 | 2 | 3;

export default function InspectionsPage() {
  const router = useRouter();
  const { user, loading: authLoading } = useAuth();

  const [inspections, setInspections] = useState<Inspection[]>([]);
  
const [selectedInspectionIds, setSelectedInspectionIds] = useState<string[]>([]);
const [bulkDeleting, setBulkDeleting] = useState(false);

  const [properties, setProperties] = useState<Property[]>([]);
  const [templates, setTemplates] = useState<InspectionTemplate[]>([]);
  const [inspectors, setInspectors] = useState<Inspector[]>([]);

  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");

  const [showScheduleModal, setShowScheduleModal] = useState(false);

  const [selectedPropertyId, setSelectedPropertyId] = useState("");
  const [selectedTemplateId, setSelectedTemplateId] = useState("");
  const [selectedInspectorId, setSelectedInspectorId] = useState("");
  const [scheduledDate, setScheduledDate] = useState("");

  const [scheduleType, setScheduleType] = useState<ScheduleType>("one_time");
  const [startDate, setStartDate] = useState("");
  const [frequencyType, setFrequencyType] = useState<FrequencyType>("weekly");
  const [intervalDays, setIntervalDays] = useState("14");
  const [visitsPerPeriod, setVisitsPerPeriod] = useState("1");
  const [previewVisitDates, setPreviewVisitDates] = useState<string[]>([]);
const [showDatePreview, setShowDatePreview] = useState(false);
  const [generationWindowDays, setGenerationWindowDays] =
  useState<GenerationWindowDays>(1);

  useEffect(() => {
    if (authLoading) return;

    if (!user) {
      router.push("/login");
      return;
    }

    loadPageData();
  }, [user, authLoading, router]);

  async function loadPageData() {
    try {
      setLoading(true);
      setError("");

      const supabase = getSupabaseClient();

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id")
        .eq("id", user?.id)
        .single();

      if (profileError) {
        throw profileError;
      }

      if (!profile?.organization_id) {
        throw new Error("Your account is not connected to an organization.");
      }

      const organizationId = profile.organization_id;

      const [
        inspectionsResult,
        propertiesResult,
        templatesResult,
        inspectorsResult,
      ] = await Promise.all([
        supabase
          .from("inspections")
          .select(
            `
            id,
            property_id,
            scheduled_date,
            completed_at,
            status,
            notes,
            properties (
  name,
  address,
  city,
  state,
  zip_code
)
          `
          )
          .eq("organization_id", organizationId)
          .order("scheduled_date", { ascending: true }),

        supabase
          .from("properties")
          .select("id, name")
          .eq("organization_id", organizationId)
          .eq("status", "Active")
          .order("name", { ascending: true }),

        supabase
          .from("inspection_templates")
          .select(
            "id, name, package_type, monthly_price, visits_per_month"
          )
          .eq("organization_id", organizationId)
          .eq("is_active", true)
          .order("name", { ascending: true }),

        supabase
          .from("profiles")
          .select("id, full_name, role")
          .eq("organization_id", organizationId)
          .order("full_name", { ascending: true }),
      ]);

      if (inspectionsResult.error) {
        throw inspectionsResult.error;
      }

      if (propertiesResult.error) {
        throw propertiesResult.error;
      }

      if (templatesResult.error) {
        throw templatesResult.error;
      }

      if (inspectorsResult.error) {
        throw inspectorsResult.error;
      }
     
      const formattedInspections: Inspection[] = (
        inspectionsResult.data || []
      ).map((inspection: any) => ({
        id: inspection.id,
        property_id: inspection.property_id,
        scheduled_date: inspection.scheduled_date,
        completed_at: inspection.completed_at,
        status: inspection.status,
        notes: inspection.notes,
        property: inspection.properties
        ? {
            name: inspection.properties.name,
            address: inspection.properties.address,
            city: inspection.properties.city,
            state: inspection.properties.state,
            zip_code: inspection.properties.zip_code,
          }
        : null,
      }));
    
      setInspections(formattedInspections);
      setProperties(propertiesResult.data || []);
      setTemplates(templatesResult.data || []);
      setInspectors(inspectorsResult.data || []);
    } catch (err: any) {
      console.error("Error loading inspections:", err);
      setError(err?.message || "Unable to load inspections.");
    } finally {
      setLoading(false);
    }
  }

  async function handleDeleteInspection(inspectionId: string) {
    const confirmed = window.confirm(
      "Are you sure you want to delete this inspection? Its checklist items, photos records, and linked inspection work orders will also be deleted. This cannot be undone."
    );

    if (!confirmed) {
      return;
    }

    if (!user) {
      setError("You must be signed in to delete an inspection.");
      return;
    }

    try {
      setError("");

      const supabase = getSupabaseClient();

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id")
        .eq("id", user.id)
        .single();

      if (profileError) {
        throw profileError;
      }

      if (!profile?.organization_id) {
        throw new Error("Your account is not connected to an organization.");
      }

      const { data: deletedInspection, error: deleteError } = await supabase
        .from("inspections")
        .delete()
        .eq("id", inspectionId)
        .eq("organization_id", profile.organization_id)
        .select("id")
        .maybeSingle();

      if (deleteError) {
        throw deleteError;
      }

      if (!deletedInspection) {
        throw new Error(
          "The inspection was not deleted. It may not exist or you may not have permission to delete it."
        );
      }

      await loadPageData();
    } catch (err: any) {
      console.error("Error deleting inspection:", err);
      setError(err?.message || "Unable to delete inspection.");
    }
  }

  async function handleBulkDeleteInspections() {
    if (selectedInspectionIds.length === 0) {
      setError("Select at least one inspection to delete.");
      return;
    }

    const selectedIds = [...selectedInspectionIds];
    const selectedCount = selectedIds.length;
    const confirmed = window.confirm(
      `Are you sure you want to delete ${selectedCount} selected inspection(s)? Their related checklist items, photo records, and linked inspection work orders will also be deleted. This cannot be undone.`
    );

    if (!confirmed) return;

    if (!user) {
      setError("You must be signed in to delete inspections.");
      return;
    }

    try {
      setBulkDeleting(true);
      setError("");

      const supabase = getSupabaseClient();

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id")
        .eq("id", user.id)
        .single();

      if (profileError) throw profileError;

      if (!profile?.organization_id) {
        throw new Error("Your account is not connected to an organization.");
      }

      const { data: deletedInspections, error: deleteError } = await supabase
        .from("inspections")
        .delete()
        .eq("organization_id", profile.organization_id)
        .in("id", selectedIds)
        .select("id");

      if (deleteError) throw deleteError;

      const deletedCount = deletedInspections?.length ?? 0;

      if (deletedCount === 0) {
        throw new Error(
          "No inspections were deleted. They may no longer exist or you may not have permission."
        );
      }

      setSelectedInspectionIds([]);
      await loadPageData();

      if (deletedCount < selectedCount) {
        setError(
          `${deletedCount} inspection(s) deleted. Some selected inspections could not be deleted.`
        );
      }
    } catch (err: any) {
      console.error("Error bulk deleting inspections:", err);
      setError(err?.message || "Unable to delete selected inspections.");
    } finally {
      setBulkDeleting(false);
    }
  }

  function getTodayInputValue() {
    const today = new Date();
    const year = today.getFullYear();
    const month = String(today.getMonth() + 1).padStart(2, "0");
    const day = String(today.getDate()).padStart(2, "0");

    return `${year}-${month}-${day}`;
  }

  function resetScheduleForm() {
    setSelectedPropertyId("");
    setSelectedTemplateId("");
    setSelectedInspectorId("");
    setScheduledDate("");
    setScheduleType("one_time");
    setStartDate("");
    setFrequencyType("weekly");
    setIntervalDays("14");
    setVisitsPerPeriod("1");
    setGenerationWindowDays(1);
    setPreviewVisitDates([]);
setShowDatePreview(false);
  }

  function openScheduleModal() {
    setError("");

    setSelectedPropertyId(
      properties.length === 1 ? properties[0].id : ""
    );

    const initialTemplateId =
      templates.length === 1 ? templates[0].id : "";

    setSelectedTemplateId(initialTemplateId);

    setSelectedInspectorId("");

    const today = getTodayInputValue();

    setScheduledDate(today);
    setStartDate(today);
    setScheduleType("one_time");
    setFrequencyType("weekly");
    setIntervalDays("14");
    setGenerationWindowDays(1);
    setVisitsPerPeriod(
      getDefaultVisitsPerPeriod(initialTemplateId, "weekly")
    );

    setShowScheduleModal(true);
  }

  function closeScheduleModal() {
    if (saving) return;

    setShowScheduleModal(false);
  }

  function getDefaultVisitsPerPeriod(
    templateId: string,
    frequency: FrequencyType
  ) {
    if (frequency === "monthly" && templateId) {
      const selectedTemplate = templates.find(
        (template) => template.id === templateId
      );

      if (
        selectedTemplate &&
        Number.isFinite(selectedTemplate.visits_per_month) &&
        selectedTemplate.visits_per_month > 0
      ) {
        return String(selectedTemplate.visits_per_month);
      }
    }

    return "1";
  }

  function handleTemplateChange(templateId: string) {
    setSelectedTemplateId(templateId);

    if (frequencyType === "monthly") {
      setVisitsPerPeriod(
        getDefaultVisitsPerPeriod(templateId, "monthly")
      );
    }
  }

  function handleFrequencyChange(frequency: FrequencyType) {
    setFrequencyType(frequency);

    if (frequency === "monthly") {
      setVisitsPerPeriod(
        getDefaultVisitsPerPeriod(selectedTemplateId, "monthly")
      );
    }
  }

  function parseDateInput(value: string) {
    const [year, month, day] = value.split("-").map(Number);
    return new Date(year, month - 1, day);
  }

  function formatDateInput(date: Date) {
    const year = date.getFullYear();
    const month = String(date.getMonth() + 1).padStart(2, "0");
    const day = String(date.getDate()).padStart(2, "0");

    return `${year}-${month}-${day}`;
  }

  function addMonthsClamped(date: Date, months: number) {
    const originalDay = date.getDate();
    const result = new Date(date.getFullYear(), date.getMonth() + months, 1);
    const lastDayOfMonth = new Date(
      result.getFullYear(),
      result.getMonth() + 1,
      0
    ).getDate();

    result.setDate(Math.min(originalDay, lastDayOfMonth));
    return result;
  }

  
  function generateVisitDates(
    visitStartDate: string,
    frequency: FrequencyType,
    customIntervalDays: number,
    windowMonths: GenerationWindowDays,
    visitsPerMonth: number
  )
{
  const start = parseDateInput(visitStartDate);
  const windowEnd = addMonthsClamped(start, windowMonths);

  const dates: string[] = [];
  const maxIterations = 400;

 
if (frequency === "monthly") {
  for (let monthOffset = 0; monthOffset < windowMonths; monthOffset++) {
    const monthStart = addMonthsClamped(start, monthOffset);

    const monthEnd = new Date(
      monthStart.getFullYear(),
      monthStart.getMonth() + 1,
      0
    );

    const firstDay =
      monthOffset === 0 ? monthStart.getDate() : 1;

    const daysAvailable = monthEnd.getDate() - firstDay + 1;
    const visitsThisMonth = Math.min(visitsPerMonth, daysAvailable);

    for (let visitIndex = 0; visitIndex < visitsThisMonth; visitIndex++) {
      const dayOffset = Math.floor(
        (visitIndex * daysAvailable) / visitsThisMonth
      );

      const suggestedDate = new Date(
        monthStart.getFullYear(),
        monthStart.getMonth(),
        firstDay + dayOffset
      );

      dates.push(formatDateInput(suggestedDate));
    }
  }

  return dates;
}


  const stepDays = frequency === "weekly" ? 7 : customIntervalDays;
  const current = new Date(start);

  for (let index = 0; index < maxIterations; index++) {
    if (current > windowEnd) {
      break;
    }

    dates.push(formatDateInput(current));
    current.setDate(current.getDate() + stepDays);
  }

  return dates;
}

  async function createChecklistSnapshots(
    supabase: ReturnType<typeof getSupabaseClient>,
    inspectionIds: string[],
    templateItems: TemplateItemSnapshot[]
  ) {
    if (inspectionIds.length === 0 || templateItems.length === 0) {
      return;
    }

    const inspectionItems = inspectionIds.flatMap((inspectionId) =>
      templateItems.map((item) => ({
        inspection_id: inspectionId,
        template_item_id: item.id,
        name: item.name,
        description: item.description,
        category: item.category,
        sort_order: item.sort_order,
      }))
    );

    const { error: inspectionItemsError } = await supabase
      .from("inspection_items")
      .insert(inspectionItems);

    if (inspectionItemsError) {
      throw inspectionItemsError;
    }
  }

  async function scheduleRecurringInspections(approvedDates: string[]) {
    if (!startDate) {
      setError("Please select a start date.");
      return;
    }

    if (!frequencyType) {
      setError("Please select a frequency.");
      return;
    }

    const parsedIntervalDays = Number(intervalDays);

    if (frequencyType === "custom") {
      if (
        !Number.isInteger(parsedIntervalDays) ||
        parsedIntervalDays < 1
      ) {
        setError(
          "Please enter a custom interval of at least 1 day between visits."
        );
        return;
      }
    }

    const parsedVisitsPerPeriod = Number(visitsPerPeriod);

    if (
      !Number.isInteger(parsedVisitsPerPeriod) ||
      parsedVisitsPerPeriod < 1
    ) {
      setError("Please enter the number of visits per period.");
      return;
    }

  
if (
  generationWindowDays !== 1 &&
  generationWindowDays !== 2 &&
  generationWindowDays !== 3
) {
  setError("Please choose 1, 2, or 3 calendar months.");
  return;
}


   
const visitDates = [...approvedDates].sort();

if (visitDates.length === 0) {
  setError("Please preview and approve at least one inspection date.");
  return;
}

if (visitDates.some((date) => !date || date < startDate)) {
  setError("Each inspection date must be on or after the start date.");
  return;
}

if (new Set(visitDates).size !== visitDates.length) {
  setError("Each inspection must have a different date. Please remove duplicate dates.");
  return;
}


    if (visitDates.length === 0) {
      setError(
        "No inspection dates fall within the selected generation window."
      );
      return;
    }

    const selectedProperty = properties.find(
      (property) => property.id === selectedPropertyId
    );
    const selectedTemplate = templates.find(
      (template) => template.id === selectedTemplateId
    );

    let createdPlanId: string | null = null;
    let createdInspectionIds: string[] = [];

    try {
      setSaving(true);
      setError("");

      const supabase = getSupabaseClient();

      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("id, organization_id, role")
        .eq("id", user!.id)
        .single();

      if (profileError) {
        throw profileError;
      }

      if (!profile?.organization_id) {
        throw new Error("Your account is not connected to an organization.");
      }

      const organizationId = profile.organization_id;
     
      const { data: adminCheck, error: adminCheckError } = await supabase.rpc(
        "is_inspection_admin",
        { p_organization_id: organizationId }
      );
      
     
      const planName = [
        selectedProperty?.name,
        selectedTemplate?.name,
      ]
        .filter(Boolean)
        .join(" â€” ");

      const { data: existingInspections, error: existingInspectionsError } =
        await supabase
 
          .from("inspections")
          .select("scheduled_date")
          .eq("organization_id", organizationId)
          .eq("property_id", selectedPropertyId)
          .eq("template_id", selectedTemplateId)
          .in("scheduled_date", visitDates);

      if (existingInspectionsError) {
        throw new Error(
          existingInspectionsError.message ||
            "Unable to check for existing inspections."
        );
      }

      const existingDates = new Set(
        (existingInspections || []).map(
          (inspection: { scheduled_date: string }) => inspection.scheduled_date
        )
      );

      const datesToCreate = visitDates.filter(
        (date) => !existingDates.has(date)
      );

      if (datesToCreate.length === 0) {
        throw new Error(
          "All inspection dates in this window already exist for this property and package. No duplicates were created."
        );
      }
     
       
      const { data: newPlan, error: planError } = await supabase
        .from("property_inspection_plans")
        .insert({
          organization_id: organizationId,
          property_id: selectedPropertyId,
          template_id: selectedTemplateId,
          name: planName || "Recurring inspection plan",
          description: `Recurring ${frequencyType} inspections`,
          frequency_type: frequencyType,
          visits_per_period: parsedVisitsPerPeriod,
          is_active: true,
          start_date: startDate,
          interval_days:
            frequencyType === "weekly"
              ? 7
              : frequencyType === "custom"
                ? parsedIntervalDays
                : null,
                generation_window_days: generationWindowDays * 30,
          inspector_id: selectedInspectorId || null,
        })
        .select("id")
        .single();

      if (planError) {
        throw new Error(
          planError.message ||
            "The recurring inspection plan could not be created."
        );
      }

      if (!newPlan?.id) {
        throw new Error("The recurring inspection plan could not be created.");
      }

      createdPlanId = newPlan.id;

      const { data: templateItems, error: templateItemsError } =
        await supabase
          .from("inspection_template_items")
          .select(
            `
            id,
            name,
            description,
            category,
            sort_order
          `
          )
          .eq("template_id", selectedTemplateId)
          .eq("is_active", true)
          .order("sort_order", { ascending: true });

      if (templateItemsError) {
        throw templateItemsError;
      }

      if (datesToCreate.length > 0) {
        const inspectionRows = datesToCreate.map((date) => ({
          organization_id: organizationId,
          property_id: selectedPropertyId,
          template_id: selectedTemplateId,
          inspector_id: selectedInspectorId || null,
          scheduled_date: date,
          status: "scheduled",
          inspection_plan_id: createdPlanId,
        }));
       
 

const { error: inspectionsError } = await supabase
.from("inspections")
.insert(inspectionRows);

        if (inspectionsError) {
          throw new Error(
            inspectionsError.message ||
              "The recurring inspections could not be created."
          );
        }

        const { data: insertedInspections, error: fetchError } = await supabase
        .from("inspections")
        .select("id")
        .eq("organization_id", organizationId)
        .eq("inspection_plan_id", createdPlanId);
      
      if (fetchError) {
        throw new Error(fetchError.message);
      }
      
      createdInspectionIds = (insertedInspections || []).map(
        (inspection: { id: string }) => inspection.id
      );

        if (createdInspectionIds.length !== datesToCreate.length) {
          throw new Error("The recurring inspections could not be created.");
        }

        if (templateItems && templateItems.length > 0) {
          try {
            await createChecklistSnapshots(
              supabase,
              createdInspectionIds,
              templateItems
            );
          } catch (itemsError: any) {
            throw new Error(
              itemsError?.message ||
                "The inspection checklists could not be created."
            );
          }
        }
      }

      setShowScheduleModal(false);
      resetScheduleForm();
      await loadPageData();
    } catch (err: any) {
      console.error("Error scheduling recurring inspections:", err);

      const supabase = getSupabaseClient();

      if (createdPlanId) {
        await supabase
          .from("inspections")
          .delete()
          .eq("inspection_plan_id", createdPlanId);
      } else if (createdInspectionIds.length > 0) {
        await supabase
          .from("inspections")
          .delete()
          .in("id", createdInspectionIds);
      }

      if (createdPlanId) {
        await supabase
          .from("property_inspection_plans")
          .delete()
          .eq("id", createdPlanId);
      }

      setError(err?.message || "Unable to schedule recurring inspections.");
    } finally {
      setSaving(false);
    }
  }

  function previewRecurringInspections() {
    if (!selectedPropertyId) {
      setError("Please select a property.");
      return;
    }
  
    if (!selectedTemplateId) {
      setError("Please select an inspection package.");
      return;
    }
  
    if (!startDate) {
      setError("Please select a start date.");
      return;
    }
  
    if (!user?.id) {
      setError("You must be logged in to schedule inspections.");
      return;
    }
  
    const parsedIntervalDays = Number(intervalDays);
    const parsedVisitsPerPeriod = Number(visitsPerPeriod);
  
    if (
      frequencyType === "custom" &&
      (!Number.isInteger(parsedIntervalDays) || parsedIntervalDays < 1)
    ) {
      setError("Please enter a custom interval of at least 1 day.");
      return;
    }
  
    if (
      !Number.isInteger(parsedVisitsPerPeriod) ||
      parsedVisitsPerPeriod < 1
    ) {
      setError("Please enter at least 1 visit per period.");
      return;
    }
  
    const dates = generateVisitDates(
      startDate,
      frequencyType,
      parsedIntervalDays,
      generationWindowDays,
      parsedVisitsPerPeriod
    );
  
    if (dates.length === 0) {
      setError("No inspection dates were generated.");
      return;
    }
  
    setPreviewVisitDates(dates);
    setShowDatePreview(true);
    setError("");
  }
  
  async function scheduleInspection() {
    if (!selectedPropertyId) {
      setError("Please select a property.");
      return;
    }

    if (!selectedTemplateId) {
      setError("Please select an inspection package.");
      return;
    }

    if (!user?.id) {
      setError("You must be logged in to schedule an inspection.");
      return;
    }

    if (scheduleType === "recurring") {
      previewRecurringInspections();
return;
    }

    if (!scheduledDate) {
      setError("Please select an inspection date.");
      return;
    }

    try {
      setSaving(true);
      setError("");

      const supabase = getSupabaseClient();
      console.log("Scheduling user ID:", user?.id);
      const { data: profile, error: profileError } = await supabase
        .from("profiles")
        .select("organization_id")
        .eq("id", user.id)
        .single();

      if (profileError) {
        throw profileError;
      }

      if (!profile?.organization_id) {
        throw new Error("Your account is not connected to an organization.");
      }

      const organizationId = profile.organization_id;
      console.log("Inspection scheduling identity:", {
        appUserId: user.id,
        organizationId,
      });
      /*
       * First create the inspection itself.
       */
      const { data: newInspection, error: inspectionError } =
        await supabase
          .from("inspections")
          .insert({
            organization_id: organizationId,
            property_id: selectedPropertyId,
            template_id: selectedTemplateId,
            inspector_id: selectedInspectorId || null,
            scheduled_date: scheduledDate,
            status: "scheduled",
          })
          .select("id")
          .single();

      if (inspectionError) {
        throw inspectionError;
      }

      if (!newInspection?.id) {
        throw new Error("The inspection could not be created.");
      }

      /*
       * Get the checklist items from the selected package.
       */
      const { data: templateItems, error: templateItemsError } =
        await supabase
          .from("inspection_template_items")
          .select(
            `
            id,
            name,
            description,
            category,
            sort_order
          `
          )
          .eq("template_id", selectedTemplateId)
          .eq("is_active", true)
          .order("sort_order", { ascending: true });

      if (templateItemsError) {
        await supabase
          .from("inspections")
          .delete()
          .eq("id", newInspection.id);

        throw templateItemsError;
      }

      /*
       * Create the inspection checklist snapshot.
       */
      if (templateItems && templateItems.length > 0) {
        const inspectionItems = templateItems.map((item) => ({
          inspection_id: newInspection.id,
          template_item_id: item.id,
          name: item.name,
          description: item.description,
          category: item.category,
          sort_order: item.sort_order,
        }));

        const { error: inspectionItemsError } = await supabase
          .from("inspection_items")
          .insert(inspectionItems);

        if (inspectionItemsError) {
          await supabase
            .from("inspections")
            .delete()
            .eq("id", newInspection.id);

          throw inspectionItemsError;
        }
      }

      /*
       * Close the modal and refresh the inspection schedule.
       */
      setShowScheduleModal(false);

      resetScheduleForm();

      await loadPageData();
    } catch (err: any) {
      console.error("Error scheduling inspection:", err);
      setError(err?.message || "Unable to schedule inspection.");
    } finally {
      setSaving(false);
    }
  }

  function formatDate(date: string) {
    return new Date(`${date}T00:00:00`).toLocaleDateString("en-US", {
      month: "short",
      day: "numeric",
      year: "numeric",
    });
  }

  function getStatusClasses(status: string) {
    switch (status) {
      case "completed":
        return "bg-green-100 text-green-700";

      case "in_progress":
        return "bg-blue-100 text-blue-700";

      case "cancelled":
        return "bg-gray-100 text-gray-600";

      case "scheduled":
      default:
        return "bg-amber-100 text-amber-700";
    }
  }

  function formatStatus(status: string) {
    switch (status) {
      case "in_progress":
        return "In Progress";

      case "completed":
        return "Completed";

      case "cancelled":
        return "Cancelled";

      case "scheduled":
      default:
        return "Scheduled";
    }
  }

  return (
    <AppLayout>
      <div className="p-8">
        <div className="mb-8 flex items-center justify-between">
          <div>
            <h1 className="text-3xl font-bold text-gray-900">
              Inspections
            </h1>

            <p className="mt-2 text-gray-600">
              Manage property inspections, checklists, photos, and follow-up
              work.
            </p>
          </div>

          <div className="flex items-center gap-3">
            <button
              type="button"
              onClick={openScheduleModal}
              className="rounded-lg bg-[#102A43] px-4 py-2 text-sm font-medium text-white hover:bg-[#163A5C]"
            >
              Schedule Inspection
            </button>

            <button
              type="button"
              onClick={() => loadPageData()}
              className="rounded-lg border border-gray-300 bg-white px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50"
            >
              Refresh
            </button>
          </div>
        </div>

        {error && (
          <div className="mb-6 rounded-lg border border-red-200 bg-red-50 p-4 text-sm text-red-700">
            {error}
          </div>
        )}

        <div className="mb-8 grid grid-cols-1 gap-6 md:grid-cols-3">
          <div className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <p className="text-sm font-medium text-gray-500">
              Total Inspections
            </p>

            <p className="mt-2 text-3xl font-bold text-gray-900">
              {inspections.length}
            </p>
          </div>

          <div className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <p className="text-sm font-medium text-gray-500">
              Scheduled
            </p>

            <p className="mt-2 text-3xl font-bold text-gray-900">
              {
                inspections.filter(
                  (inspection) => inspection.status === "scheduled"
                ).length
              }
            </p>
          </div>

          <div className="rounded-xl border border-gray-200 bg-white p-6 shadow-sm">
            <p className="text-sm font-medium text-gray-500">
              Completed
            </p>

            <p className="mt-2 text-3xl font-bold text-gray-900">
              {
                inspections.filter(
                  (inspection) => inspection.status === "completed"
                ).length
              }
            </p>
          </div>
        </div>

        <div className="overflow-hidden rounded-xl border border-gray-200 bg-white shadow-sm">
          <div className="border-b border-gray-200 px-6 py-5">
            <h2 className="text-lg font-semibold text-gray-900">
              Inspection Schedule
            </h2>
          </div>

          {loading ? (
            <div className="p-8 text-center text-gray-500">
              Loading inspections...
            </div>
          ) : inspections.length === 0 ? (
            <div className="p-12 text-center">
              <h3 className="text-lg font-semibold text-gray-900">
                No inspections yet
              </h3>

              <p className="mt-2 text-sm text-gray-500">
                Inspection visits will appear here once they are scheduled.
              </p>
            </div>
          ) : (
            <>    
<div className="border-b border-gray-200 bg-gray-50 px-6 py-4">
  <div className="flex flex-wrap items-center justify-between gap-3">
    <label className="flex items-center gap-2 text-sm font-medium text-gray-700">
      <input
        type="checkbox"
        checked={
          inspections.length > 0 &&
          selectedInspectionIds.length === inspections.length
        }
        onChange={(event) => {
          setSelectedInspectionIds(
            event.target.checked ? inspections.map((inspection) => inspection.id) : []
          );
        }}
        className="h-4 w-4 rounded border-gray-300 text-blue-600"
      />
      Select All
    </label>

    <button
      type="button"
      disabled={selectedInspectionIds.length === 0 || bulkDeleting}
      onClick={handleBulkDeleteInspections}
      className="rounded-lg border border-red-200 px-4 py-2 text-sm font-medium text-red-600 transition hover:bg-red-50 disabled:cursor-not-allowed disabled:opacity-50"
    >
      {bulkDeleting ? "Deleting..." : `Delete Selected (${selectedInspectionIds.length})`}
    </button>
  </div>
</div>

<div className="divide-y divide-gray-200">

            
{inspections.map((inspection) => (
  
<div
  key={inspection.id}
  className="flex items-center justify-between gap-4 border-b border-gray-100 px-6 py-5 last:border-b-0 hover:bg-gray-50"
>
  <input
    type="checkbox"
    checked={selectedInspectionIds.includes(inspection.id)}
    onChange={(event) => {
      setSelectedInspectionIds((current) =>
        event.target.checked
          ? [...current, inspection.id]
          : current.filter((id) => id !== inspection.id)
      );
    }}
    onClick={(event) => event.stopPropagation()}
    aria-label={`Select inspection for ${inspection.property?.name || "property"}`}
    className="h-4 w-4 flex-shrink-0 rounded border-gray-300 text-blue-600"
  />

    <button
      type="button"
      onClick={() => router.push(`/inspections/${inspection.id}`)}
      className="flex min-w-0 flex-1 items-center justify-between gap-4 text-left"
    >
      <div className="min-w-0">
      <h3 className="truncate font-semibold text-gray-900">
  {inspection.property?.name || "Property"}
</h3>

<p className="mt-1 text-sm text-gray-500">
  {[
    inspection.property?.address,
    inspection.property?.city,
    inspection.property?.state,
    inspection.property?.zip_code,
  ]
    .filter(Boolean)
    .join(", ")}
</p>

        <p className="mt-1 text-sm text-gray-500">
          Scheduled for {formatDate(inspection.scheduled_date)}
        </p>

        {inspection.notes && (
          <p className="mt-1 truncate text-sm text-gray-500">
            {inspection.notes}
          </p>
        )}
      </div>

      <div className="ml-4 flex flex-shrink-0 items-center gap-4">
        <span
          className={`rounded-full px-3 py-1 text-xs font-medium ${getStatusClasses(
            inspection.status
          )}`}
        >
          {formatStatus(inspection.status)}
        </span>

        <span className="text-gray-400">→</span>
      </div>
    </button>

    <button
      type="button"
      onClick={() => handleDeleteInspection(inspection.id)}
      className="flex-shrink-0 rounded-lg border border-red-200 px-3 py-2 text-sm font-medium text-red-600 transition hover:bg-red-50"
      aria-label={`Delete inspection for ${
        inspection.property?.name || "property"
      }`}
    >
      Delete
    </button>
  </div>
))}

            </div>
            </>
          )}
        </div>
      </div>

      {showScheduleModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/40 p-4">
          <div className="flex max-h-[90vh] w-full max-w-lg flex-col overflow-hidden rounded-2xl bg-white shadow-xl">
            <div className="border-b border-gray-200 px-6 py-5">
              <h2 className="text-xl font-semibold text-gray-900">
                Schedule Inspection
              </h2>

              <p className="mt-1 text-sm text-gray-500">
                Schedule a one-time visit or a recurring inspection plan using
                one of your inspection packages.
              </p>
            </div>

            <div className="space-y-5 overflow-y-auto px-6 py-6">
              {error && (
                <div className="rounded-lg border border-red-200 bg-red-50 p-3 text-sm text-red-700">
                  {error}
                </div>
              )}

              <div>
                <p className="mb-2 block text-sm font-medium text-gray-700">
                  Scheduling Type
                </p>

                <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                  <label className="flex cursor-pointer items-start gap-3 rounded-lg border border-gray-300 bg-white px-3 py-3 text-sm text-gray-900 has-[:checked]:border-[#102A43] has-[:checked]:ring-1 has-[:checked]:ring-[#102A43]">
                    <input
                      type="radio"
                      name="inspection-schedule-type"
                      value="one_time"
                      checked={scheduleType === "one_time"}
                      onChange={() => setScheduleType("one_time")}
                      className="mt-0.5"
                    />
                    <span>
                      <span className="block font-medium">
                        One-time inspection
                      </span>
                      <span className="mt-0.5 block text-xs text-gray-500">
                        Schedule a single visit.
                      </span>
                    </span>
                  </label>

                  <label className="flex cursor-pointer items-start gap-3 rounded-lg border border-gray-300 bg-white px-3 py-3 text-sm text-gray-900 has-[:checked]:border-[#102A43] has-[:checked]:ring-1 has-[:checked]:ring-[#102A43]">
                    <input
                      type="radio"
                      name="inspection-schedule-type"
                      value="recurring"
                      checked={scheduleType === "recurring"}
                      onChange={() => setScheduleType("recurring")}
                      className="mt-0.5"
                    />
                    <span>
                      <span className="block font-medium">
                        Recurring inspections
                      </span>
                      <span className="mt-0.5 block text-xs text-gray-500">
                        Create a repeating visit plan.
                      </span>
                    </span>
                  </label>
                </div>
              </div>

              <div>
                <label
                  htmlFor="inspection-property"
                  className="mb-2 block text-sm font-medium text-gray-700"
                >
                  Property
                </label>

                <select
                  id="inspection-property"
                  value={selectedPropertyId}
                  onChange={(event) =>
                    setSelectedPropertyId(event.target.value)
                  }
                  className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
                >
                  <option value="">Select a property</option>

                  {properties.map((property) => (
                    <option key={property.id} value={property.id}>
                      {property.name}
                    </option>
                  ))}
                </select>

                {properties.length === 0 && (
                  <p className="mt-2 text-xs text-amber-600">
                    No active properties are available.
                  </p>
                )}
              </div>

              <div>
                <label
                  htmlFor="inspection-package"
                  className="mb-2 block text-sm font-medium text-gray-700"
                >
                  Inspection Package
                </label>

                <select
                  id="inspection-package"
                  value={selectedTemplateId}
                  onChange={(event) =>
                    handleTemplateChange(event.target.value)
                  }
                  className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
                >
                  <option value="">Select an inspection package</option>

                  {templates.map((template) => (
                    <option key={template.id} value={template.id}>
                      {template.name}
                      {template.package_type
                        ? ` â€” ${template.package_type}`
                        : ""}
                    </option>
                  ))}
                </select>

                {templates.length === 0 && (
                  <p className="mt-2 text-xs text-amber-600">
                    No active inspection packages are available. Create a
                    package first.
                  </p>
                )}
              </div>

              <div>
                <label
                  htmlFor="inspection-inspector"
                  className="mb-2 block text-sm font-medium text-gray-700"
                >
                  Inspector
                  <span className="ml-1 font-normal text-gray-400">
                    (Optional)
                  </span>
                </label>

                <select
                  id="inspection-inspector"
                  value={selectedInspectorId}
                  onChange={(event) =>
                    setSelectedInspectorId(event.target.value)
                  }
                  className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
                >
                  <option value="">Assign later</option>

                  {inspectors.map((inspector) => (
                    <option key={inspector.id} value={inspector.id}>
                      {inspector.full_name || "Team Member"}
                      {inspector.role ? ` â€” ${inspector.role}` : ""}
                    </option>
                  ))}
                </select>
              </div>

              {scheduleType === "one_time" ? (
                <div>
                  <label
                    htmlFor="inspection-date"
                    className="mb-2 block text-sm font-medium text-gray-700"
                  >
                    Inspection Date
                  </label>

                  <input
                    id="inspection-date"
                    type="date"
                    value={scheduledDate}
                    onChange={(event) =>
                      setScheduledDate(event.target.value)
                    }
                    className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
                  />
                </div>
              ) : (
                <>
                  <div>
                    <label
                      htmlFor="inspection-start-date"
                      className="mb-2 block text-sm font-medium text-gray-700"
                    >
                      Start Date
                    </label>

                    <input
                      id="inspection-start-date"
                      type="date"
                      value={startDate}
                      onChange={(event) => setStartDate(event.target.value)}
                      className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
                    />
                  </div>

                  <div>
                    <label
                      htmlFor="inspection-frequency"
                      className="mb-2 block text-sm font-medium text-gray-700"
                    >
                      Frequency
                    </label>

                    <select
                      id="inspection-frequency"
                      value={frequencyType}
                      onChange={(event) =>
                        handleFrequencyChange(
                          event.target.value as FrequencyType
                        )
                      }
                      className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
                    >
                      <option value="weekly">Weekly</option>
                      <option value="monthly">Monthly</option>
                      <option value="custom">Custom interval</option>
                    </select>
                  </div>

                  {frequencyType === "custom" && (
                    <div>
                      <label
                        htmlFor="inspection-interval-days"
                        className="mb-2 block text-sm font-medium text-gray-700"
                      >
                        Days Between Visits
                      </label>

                      <input
                        id="inspection-interval-days"
                        type="number"
                        min={1}
                        step={1}
                        value={intervalDays}
                        onChange={(event) =>
                          setIntervalDays(event.target.value)
                        }
                        className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
                      />
                    </div>
                  )}

                  <div>
                    <label
                      htmlFor="inspection-visits-per-period"
                      className="mb-2 block text-sm font-medium text-gray-700"
                    >
                      Visits Per Period
                    </label>

                    <input
                      id="inspection-visits-per-period"
                      type="number"
                      min={1}
                      step={1}
                      value={visitsPerPeriod}
                      onChange={(event) =>
                        setVisitsPerPeriod(event.target.value)
                      }
                      className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
                    />

                    {frequencyType === "monthly" && (
                      <p className="mt-2 text-xs text-gray-500">
                        Defaults to the selected packageâ€™s visits per month
                        when available.
                      </p>
                    )}
                  </div>

                  <div>
                    <label
                      htmlFor="inspection-generation-window"
                      className="mb-2 block text-sm font-medium text-gray-700"
                    >
                      Generate Visits For
                    </label>

                  
<select
  id="inspection-generation-window"
  value={generationWindowDays}
  onChange={(event) =>
    setGenerationWindowDays(
      Number(event.target.value) as GenerationWindowDays
    )
  }
  className="w-full rounded-lg border border-gray-300 bg-white px-3 py-2.5 text-sm text-gray-900 outline-none focus:border-[#102A43] focus:ring-1 focus:ring-[#102A43]"
>
<option value={1}>1 calendar month</option>
<option value={2}>2 calendar months</option>
<option value={3}>3 calendar months</option>
</select>

                  </div>
                </>
              )}
            </div>

            {showDatePreview && scheduleType === "recurring" && (
  <div className="border-t border-gray-200 px-6 py-5">
    <h3 className="text-base font-semibold text-gray-900">
      Review Inspection Dates
    </h3>

    <p className="mt-1 text-sm text-gray-600">
      Adjust any date before confirming the recurring schedule.
    </p>

    <div className="mt-4 space-y-3">
      {previewVisitDates.map((date, index) => (
        <div
          key={`${index}-${date}`}
          className="flex items-center gap-3"
        >
          <label
            htmlFor={`preview-inspection-date-${index}`}
            className="w-24 flex-shrink-0 text-sm font-medium text-gray-700"
          >
            Visit {index + 1}
          </label>

          <input
            id={`preview-inspection-date-${index}`}
            type="date"
            value={date}
            min={startDate}
            onChange={(event) => {
              const updatedDates = [...previewVisitDates];
              updatedDates[index] = event.target.value;
              setPreviewVisitDates(updatedDates);
            }}
            className="min-w-0 flex-1 rounded-lg border border-gray-300 bg-white px-3 py-2 text-sm text-gray-900"
          />
        </div>
      ))}
    </div>

    <p className="mt-3 text-xs text-gray-500">
      {previewVisitDates.length} inspection dates generated.
      Your changes will be used when you confirm the schedule.
    </p>
  </div>
)}

        
<div className="flex items-center justify-end gap-3 border-t border-gray-200 px-6 py-4">
  <button
    type="button"
    onClick={closeScheduleModal}
    disabled={saving}
    className="rounded-lg border border-gray-300 bg-white px-4 py-2 text-sm font-medium text-gray-700 hover:bg-gray-50 disabled:cursor-not-allowed disabled:opacity-50"
  >
    Cancel
  </button>

  {showDatePreview && scheduleType === "recurring" ? (
    <button
      type="button"
      onClick={() => scheduleRecurringInspections(previewVisitDates)}
      disabled={
        saving ||
        properties.length === 0 ||
        templates.length === 0 ||
        previewVisitDates.length === 0
      }
      className="rounded-lg bg-[#102A43] px-5 py-2 text-sm font-medium text-white hover:bg-[#163A5C] disabled:cursor-not-allowed disabled:opacity-50"
    >
      {saving ? "Scheduling..." : "Confirm and Schedule"}
    </button>
  ) : (
    <button
      type="button"
      onClick={
        scheduleType === "recurring"
          ? previewRecurringInspections
          : scheduleInspection
      }
      disabled={
        saving ||
        properties.length === 0 ||
        templates.length === 0
      }
      className="rounded-lg bg-[#102A43] px-5 py-2 text-sm font-medium text-white hover:bg-[#163A5C] disabled:cursor-not-allowed disabled:opacity-50"
    >
      {saving
        ? "Scheduling..."
        : scheduleType === "recurring"
          ? "Preview Dates"
          : "Schedule Inspection"}
    </button>
  )}
</div>

          </div>
        </div>
      )}
    </AppLayout>
  );
}

