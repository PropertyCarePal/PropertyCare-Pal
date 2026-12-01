
import { Resend } from "resend";

const resend = new Resend(process.env.RESEND_API_KEY);

export class ResendApiError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "ResendApiError";
  }
}

type SendEmailParams = {
  to: string | string[];
  subject: string;
  html: string;
  idempotencyKey: string;
};

export async function sendEmail({
  to,
  subject,
  html,
  idempotencyKey,
}: SendEmailParams) {
  if (!process.env.RESEND_API_KEY) {
    throw new Error("RESEND_API_KEY is not configured.");
  }

  if (!idempotencyKey || idempotencyKey.length > 256) {
    throw new Error("A valid idempotency key is required.");
  }

  const { data, error } = await resend.emails.send(
    {
      from: "PropertyCare Pal <notifications@propertycarepal.com>",
      to,
      subject,
      html,
    },
    {
      idempotencyKey,
    }
  );

  if (error) {
    console.error("Resend email error:", error);
    throw new ResendApiError(error.message);
  }

  return data;
}
