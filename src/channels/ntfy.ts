import { config } from "../config.js";

type Priority = "max" | "high" | "default" | "low" | "min";

const PRIORITIES: Record<Priority, number> = { max: 5, high: 4, default: 3, low: 2, min: 1 };

export async function sendNtfy(
  title: string,
  message: string,
  priority: Priority = "high"
): Promise<void> {
  // Als JSON statt über Kopfzeilen: Ein Titel mit Emoji ist in HTTP-Kopfzeilen nicht erlaubt,
  // fetch bricht dann ab und die Meldung geht nicht raus.
  const url = config.NTFY_URL.replace(/\/+$/, "") + "/";
  const headers: Record<string, string> = { "Content-Type": "application/json" };

  // Optional auth for self-hosted ntfy with auth enabled
  if (config.NTFY_TOKEN) {
    headers["Authorization"] = `Bearer ${config.NTFY_TOKEN}`;
  }

  const res = await fetch(url, {
    method: "POST",
    headers,
    body: JSON.stringify({
      topic:    config.NTFY_TOPIC,
      title,
      message,
      priority: PRIORITIES[priority],
      tags:     ["fire", "rotating_light"],
    }),
  });

  if (!res.ok) {
    const err = await res.text();
    throw new Error(`ntfy error (${res.status}): ${err}`);
  }
}
