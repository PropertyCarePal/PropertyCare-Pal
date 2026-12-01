
import { createHash, timingSafeEqual } from "node:crypto";
import { supabaseAdmin } from "@/lib/supabase-admin";
import { sendEmail, ResendApiError } from "@/lib/email";

export const runtime = "nodejs";

const TEST_ORGANIZATION_ID =
  process.env.REMINDER_TEST_ORGANIZATION_ID;

type RecipientType = "admin" | "client" | "vendor";

type Reminder = {
  workOrderId: string;
  workOrderTitle: string;
  propertyName: string;
  dueDate: string;
  daysBefore: number;
  recipientType: RecipientType;
  recipientEmail: string;
};

function getPacificDate() {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/Los_Angeles",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(new Date());

  const part = (type: string) =>
    parts.find((item) => item.type === type)?.value ?? "";

  return `${part("year")}-${part("month")}-${part("day")}`;
}

function isValidDate(value: string) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;

  const parsed = new Date(`${value}T00:00:00Z`);

  return (
    !Number.isNaN(parsed.getTime()) &&
    parsed.toISOString().slice(0, 10) === value
  );
}

function daysBetween(start: string, end: string) {
  const startTime = Date.parse(`${start}T00:00:00Z`);
  const endTime = Date.parse(`${end}T00:00:00Z`);

  return Math.round((endTime - startTime) / 86400000);
}

function escapeHtml(value: string) {
  return value.replace(/[&<>"']/g, (character) => {
    const entities: Record<string, string> = {
      "&": "&amp;",
      "<": "&lt;",
      ">": "&gt;",
      '"': "&quot;",
      "'": "&#39;",
    };

    return entities[character];
  });
}

function getIdempotencyKey(reminder: Reminder) {
  const normalizedEmail = reminder.recipientEmail
    .trim()
    .toLowerCase();

  const hash = createHash("sha256")
    .update(
      [
        TEST_ORGANIZATION_ID,
        reminder.workOrderId,
        reminder.daysBefore,
        normalizedEmail,
      ].join("|")
    )
    .digest("hex");

  return `work-order-reminder-${hash}`;
}


async function updateDeliveryStatus(
    reminder: Reminder,
    status: "sent" | "failed" | "unknown",
    errorMessage?: string
  ) {
    const normalizedEmail = reminder.recipientEmail
      .trim()
      .toLowerCase();
  
    const now = new Date().toISOString();
  
    const updateData =
      status === "sent"
        ? {
            status: "sent",
            sent_at: now,
            error_message: null,
            updated_at: now,
          }
        : {
            status,
            sent_at: null,
            error_message:
              errorMessage?.slice(0, 1000) ??
              "Delivery outcome could not be confirmed.",
            updated_at: now,
          };
  
    const { data, error } = await supabaseAdmin
      .from("work_order_reminder_deliveries")
      .update(updateData)
      .eq("organization_id", TEST_ORGANIZATION_ID!)
      .eq("work_order_id", reminder.workOrderId)
      .eq("days_before", reminder.daysBefore)
      .eq("recipient_email", normalizedEmail)
      .eq("status", "sending")
      .select("id")
      .maybeSingle();
  
    if (error) throw error;
  
    if (!data) {
      throw new Error(
        "Could not confirm the delivery status update."
      );
    }
  }
  

function buildReminderEmail(reminder: Reminder) {
  const title = escapeHtml(reminder.workOrderTitle);
  const property = escapeHtml(reminder.propertyName);

  const dueDate = new Date(
    `${reminder.dueDate}T12:00:00Z`
  ).toLocaleDateString("en-US", {
    timeZone: "UTC",
    year: "numeric",
    month: "long",
    day: "numeric",
  });

  const timing =
    reminder.daysBefore === 7
      ? "in 7 days"
      : "tomorrow";

  return {
    subject: `Upcoming Work Reminder: ${reminder.workOrderTitle}`,
    html: `
      <div style="font-family: Arial, sans-serif; max-width: 600px; margin: auto; color: #333;">
        <h2 style="color: #263746;">PropertyCare Pal</h2>

        <p>This is a reminder about upcoming scheduled work.</p>

        <p>
          <strong>Work Order:</strong> ${title}<br />
          <strong>Property:</strong> ${property}<br />
          <strong>Due Date:</strong> ${dueDate}
        </p>

        <p>
          This work order is scheduled for ${timing}.
        </p>

        <p>
          Thank you,<br />
          PropertyCare Pal
        </p>
      </div>
    `,
  };
}

export async function POST(request: Request) {
  const cronSecret = process.env.CRON_SECRET;

  if (!cronSecret || !TEST_ORGANIZATION_ID) {
    return Response.json(
      { error: "Server configuration error." },
      { status: 500 }
    );
  }

  const authorization =
    request.headers.get("authorization") || "";

  const expected = Buffer.from(`Bearer ${cronSecret}`);
  const received = Buffer.from(authorization);

  const authorized =
    expected.length === received.length &&
    timingSafeEqual(expected, received);

  if (!authorized) {
    return Response.json(
      { error: "Unauthorized." },
      { status: 401 }
    );
  }

  const claimTestMode =
    request.headers.get("x-reminder-claim-test") === "true";

  const sendMode =
    request.headers.get("x-reminder-send") === "true";

  if (claimTestMode && sendMode) {
    return Response.json(
      { error: "Claim-test and send modes cannot run together." },
      { status: 400 }
    );
  }

  if (
    sendMode &&
    process.env.REMINDER_EMAILS_ENABLED !== "true"
  ) {
    return Response.json(
      { error: "Email delivery is currently disabled." },
      { status: 403 }
    );
  }

  try {
    const requestedTestDate =
      request.headers.get("x-reminder-test-date");

    const today = requestedTestDate || getPacificDate();

    if (!isValidDate(today)) {
      return Response.json(
        { error: "Invalid test date." },
        { status: 400 }
      );
    }

    // Only retrieve work orders from the temporary test organization.
    const { data: workOrders, error: workOrderError } =
      await supabaseAdmin
        .from("work_orders")
        .select("id, organization_id, property_id, title, status, due_date")
        .eq("organization_id", TEST_ORGANIZATION_ID)
        .in("status", ["Open", "Scheduled"])
        .not("due_date", "is", null);

    if (workOrderError) throw workOrderError;

    const eligibleWorkOrders = (workOrders ?? []).filter(
      (workOrder) => {
        const days = daysBetween(today, workOrder.due_date!);
        return days === 7 || days === 1;
      }
    );

    if (eligibleWorkOrders.length === 0) {
      return Response.json({
        success: true,
        mode: sendMode
          ? "send"
          : claimTestMode
            ? "claim-test"
            : "dry-run",
        asOfDate: today,
        organizationId: TEST_ORGANIZATION_ID,
        reminderCount: 0,
        reminders: [],
        message: "No work orders match the reminder schedule.",
      });
    }

    const workOrderIds = eligibleWorkOrders.map(
      (item) => item.id
    );

    const propertyIds = [
      ...new Set(
        eligibleWorkOrders.map((item) => item.property_id)
      ),
    ];

    // Retrieve assigned vendor contacts.
    const { data: vendorLinks, error: vendorError } =
      await supabaseAdmin
        .from("work_order_vendors")
        .select("work_order_id, company_name, email")
        .eq("organization_id", TEST_ORGANIZATION_ID)
        .in("work_order_id", workOrderIds);

    if (vendorError) throw vendorError;

    // Retrieve properties.
    const { data: properties, error: propertyError } =
      await supabaseAdmin
        .from("properties")
        .select("id, name, owner_email")
        .eq("organization_id", TEST_ORGANIZATION_ID)
        .in("id", propertyIds);

    if (propertyError) throw propertyError;

    // Retrieve organization profiles.
    const { data: profiles, error: profileError } =
      await supabaseAdmin
        .from("profiles")
        .select("id, role")
        .eq("organization_id", TEST_ORGANIZATION_ID);

    if (profileError) throw profileError;

    // Retrieve client property assignments.
    const { data: clientAssignments, error: assignmentError } =
      await supabaseAdmin
        .from("client_properties")
        .select("profile_id, property_id")
        .eq("organization_id", TEST_ORGANIZATION_ID)
        .in("property_id", propertyIds);

    if (assignmentError) throw assignmentError;

    const adminProfiles = (profiles ?? []).filter(
      (profile) => profile.role?.toLowerCase() === "admin"
    );

    const relevantProfileIds = [
      ...new Set([
        ...adminProfiles.map((profile) => profile.id),
        ...(clientAssignments ?? []).map(
          (assignment) => assignment.profile_id
        ),
      ]),
    ];

    // Retrieve account emails from Supabase Auth.
    const emailEntries = await Promise.all(
      relevantProfileIds.map(async (profileId) => {
        const { data, error } =
          await supabaseAdmin.auth.admin.getUserById(profileId);

        if (error) {
          console.error(
            "Unable to retrieve profile email:",
            profileId,
            error
          );

          return [profileId, null] as const;
        }

        return [
          profileId,
          data.user?.email?.trim() || null,
        ] as const;
      })
    );

    const profileEmails = new Map(emailEntries);

    const propertyNames = new Map(
        (properties ?? []).map((property) => [
          property.id,
          property.name,
        ])
      );
      
      const propertyOwnerEmails = new Map(
        (properties ?? []).map((property) => [
          property.id,
          property.owner_email?.trim().toLowerCase() || null,
        ])
      );

    const reminders: Reminder[] = [];

    for (const workOrder of eligibleWorkOrders) {
      const daysBefore = daysBetween(
        today,
        workOrder.due_date!
      );

      // One entry per normalized email address.
      // Admin takes precedence over client, then vendor.
      const recipients = new Map<
        string,
        {
          recipientType: RecipientType;
          recipientEmail: string;
        }
      >();

      // Organization administrators.
      for (const profile of adminProfiles) {
        const email = profileEmails.get(profile.id);

        if (email) {
          const normalized = email.trim().toLowerCase();

          if (!recipients.has(normalized)) {
            recipients.set(normalized, {
              recipientType: "admin",
              recipientEmail: normalized,
            });
          }
        }
      }
// Property owner email, when available.
const ownerEmail = propertyOwnerEmails.get(
    workOrder.property_id
  );
  
  if (ownerEmail && !recipients.has(ownerEmail)) {
    recipients.set(ownerEmail, {
      recipientType: "client",
      recipientEmail: ownerEmail,
    });
  }
      // Clients assigned to the work order property.
      for (const assignment of clientAssignments ?? []) {
        if (assignment.property_id !== workOrder.property_id) {
          continue;
        }

        const email = profileEmails.get(assignment.profile_id);

        if (email) {
          const normalized = email.trim().toLowerCase();

          if (!recipients.has(normalized)) {
            recipients.set(normalized, {
              recipientType: "client",
              recipientEmail: normalized,
            });
          }
        }
      }

      // Vendors linked to this work order.
      for (const vendor of vendorLinks ?? []) {
        if (vendor.work_order_id !== workOrder.id) continue;

        const email = vendor.email?.trim();

        if (email) {
          const normalized = email.toLowerCase();

          if (!recipients.has(normalized)) {
            recipients.set(normalized, {
              recipientType: "vendor",
              recipientEmail: normalized,
            });
          }
        }
      }

      for (const recipient of recipients.values()) {
        reminders.push({
          workOrderId: workOrder.id,
          workOrderTitle: workOrder.title,
          propertyName:
            propertyNames.get(workOrder.property_id) ?? "Property",
          dueDate: workOrder.due_date!,
          daysBefore,
          ...recipient,
        });
      }
    }

    // Preview mode never claims records or sends emails.
    if (!claimTestMode && !sendMode) {
      return Response.json({
        success: true,
        mode: "dry-run",
        asOfDate: today,
        organizationId: TEST_ORGANIZATION_ID,
        reminderCount: reminders.length,
        reminders,
        message:
          "Preview only. No emails sent and no database records changed.",
      });
    }

    const results = [];

    for (const reminder of reminders) {
      // Atomically claim this recipient's reminder.
      const { data: claimed, error: claimError } =
        await supabaseAdmin.rpc(
          "claim_work_order_reminder",
          {
            p_organization_id: TEST_ORGANIZATION_ID,
            p_work_order_id: reminder.workOrderId,
            p_days_before: reminder.daysBefore,
            p_recipient_type: reminder.recipientType,
            p_recipient_email: reminder.recipientEmail,
          }
        );

      if (claimError) throw claimError;

      if (claimed !== true) {
        results.push({
          ...reminder,
          claimed: false,
          status: "not-claimed",
        });

        continue;
      }

      if (claimTestMode) {
        const { data: released, error: releaseError } =
          await supabaseAdmin
            .from("work_order_reminder_deliveries")
            .update({
              status: "pending",
              error_message: null,
              updated_at: new Date().toISOString(),
            })
            .eq("organization_id", TEST_ORGANIZATION_ID)
            .eq("work_order_id", reminder.workOrderId)
            .eq("days_before", reminder.daysBefore)
            .eq("recipient_email", reminder.recipientEmail.toLowerCase())
            .eq("status", "sending")
            .select("id")
            .maybeSingle();
      
        if (releaseError) throw releaseError;
      
        if (!released) {
          throw new Error("Unable to release test reminder claim.");
        }
      
        results.push({
          ...reminder,
          claimed: true,
          status: "released-to-pending",
        });
      
        continue;
      }

      // Actual sending requires both send-mode request
      // and REMINDER_EMAILS_ENABLED=true.
      const email = buildReminderEmail(reminder);

      try {
        await sendEmail({
          to: reminder.recipientEmail,
          subject: email.subject,
          html: email.html,
          idempotencyKey: getIdempotencyKey(reminder),
        });
    } catch (sendError) {
        const errorMessage =
          sendError instanceof Error
            ? sendError.message
            : "Unconfirmed email delivery outcome.";
      
        const deliveryStatus =
          sendError instanceof ResendApiError
            ? "failed"
            : "unknown";
      
        try {
          await updateDeliveryStatus(
            reminder,
            deliveryStatus,
            errorMessage
          );
        } catch (statusError) {
          console.error(
            "Could not record unknown delivery status:",
            statusError
          );
        }

        results.push({
          ...reminder,
          claimed: true,
          status: "unknown",
          message:
            "Delivery could not be confirmed. Manual review required.",
        });

        continue;
      }

      // Resend accepted the request. Now record the delivery.
      try {
        await updateDeliveryStatus(reminder, "sent");

        results.push({
          ...reminder,
          claimed: true,
          status: "sent",
        });
      } catch (statusError) {
        console.error(
          "Email accepted but delivery status update failed:",
          statusError
        );

        results.push({
          ...reminder,
          claimed: true,
          status: "sending",
          message:
            "Email accepted, but the database update failed. Manual review required.",
        });
      }
    }

    return Response.json({
      success: true,
      mode: claimTestMode ? "claim-test" : "send",
      asOfDate: today,
      organizationId: TEST_ORGANIZATION_ID,
      reminderCount: reminders.length,
      results,
      message: claimTestMode
        ? "Claim test only. No emails sent."
        : "Delivery processing completed.",
    });
  } catch (error) {
    console.error("Work order reminder processing error:", error);

    return Response.json(
      { error: "Unable to process work order reminders." },
      { status: 500 }
    );
  }
}
