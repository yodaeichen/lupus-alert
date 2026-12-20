// Startet den gebauten Server gegen nachgestellte Dienste und löst einen Alarm aus. Es wird nichts nach außen gesendet.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import http from "node:http";
import net from "node:net";

const TOKEN = "test-token";
const ntfy = [], mails = [], extern = [];
let base, ntfySrv, smtpSrv, appSrv;
const listen = (srv) => new Promise((r) => srv.listen(0, "127.0.0.1", () => r(srv.address().port)));

before(async () => {
  ntfySrv = http.createServer((req, res) => {
    let body = "";
    req.on("data", (d) => (body += d)).on("end", () => { ntfy.push({ url: req.url, body: JSON.parse(body) }); res.end("{}"); });
  });
  smtpSrv = net.createServer((s) => {
    let data = false, buf = "";
    s.write("220 test\r\n");
    s.on("error", () => {});
    s.on("data", (d) => {
      buf += d;
      if (data) {
        if (!buf.includes("\r\n.\r\n")) return;
        mails.push(buf); data = false; buf = ""; s.write("250 ok\r\n"); return;
      }
      for (const line of buf.split("\r\n").slice(0, -1)) {
        if (/^EHLO/i.test(line)) s.write("250-test\r\n250 AUTH PLAIN\r\n");
        else if (/^AUTH/i.test(line)) s.write("235 ok\r\n");
        else if (/^DATA/i.test(line)) { data = true; s.write("354 go\r\n"); }
        else if (/^QUIT/i.test(line)) s.end("221 bye\r\n");
        else s.write("250 ok\r\n");
      }
      buf = "";
    });
  });
  Object.assign(process.env, {
    WEBHOOK_TOKEN: TOKEN,
    NTFY_ENABLED: "true", NTFY_URL: `http://127.0.0.1:${await listen(ntfySrv)}`, NTFY_TOPIC: "probe",
    EMAIL_ENABLED: "true", SMTP_HOST: "127.0.0.1", SMTP_PORT: String(await listen(smtpSrv)),
    SMTP_USER: "u", SMTP_PASS: "p", SMTP_FROM: "a@example.org", EMAIL_TO: "b@example.org, c@example.org",
    TELEGRAM_ENABLED: "true", TELEGRAM_BOT_TOKEN: "t", TELEGRAM_CHAT_IDS: "1, 2",
    SMS_ENABLED: "true", SMS_PROVIDER: "sipgate", SMS_TO: "+490000",
  });
  const echt = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    if (String(url).startsWith("http://127.0.0.1")) return echt(url, init);
    extern.push({ url: String(url), body: JSON.parse(init.body) });
    return new Response("{}", { status: 200 });
  };
  const { serve } = await import("@hono/node-server");
  const { default: app } = await import("../dist/server.js");
  appSrv = serve({ fetch: app.fetch, port: 0, hostname: "127.0.0.1" });
  await new Promise((r) => appSrv.once("listening", r));
  base = `http://127.0.0.1:${appSrv.address().port}`;
});
after(() => { for (const s of [appSrv, ntfySrv, smtpSrv]) { s.close(); s.closeAllConnections?.(); } });

test("Webhook nur mit Token", async () => {
  assert.equal((await fetch(`${base}/webhook/alarm`)).status, 401);
  assert.equal((await fetch(`${base}/api/events`, { headers: { Authorization: "Bearer falsch" } })).status, 401);
  assert.equal((await fetch(`${base}/health`)).status, 200);
});

test("Alarm geht über alle Kanäle raus", async () => {
  const q = new URLSearchParams({ device: "Küche <1>", event: "FIRE", location: "<script>alert(1)</script>" });
  const res = await fetch(`${base}/webhook/alarm?${q}`, { headers: { Authorization: `Bearer ${TOKEN}` } });
  const { dispatched } = await res.json();
  assert.deepEqual(dispatched.map((d) => [d.channel, d.ok, d.error]).sort(),
    [["email", true, undefined], ["ntfy", true, undefined], ["sms", true, undefined], ["telegram", true, undefined]]);
  assert.equal(ntfy[0].url, "/");
  assert.equal(ntfy[0].body.topic, "probe");
  assert.equal(ntfy[0].body.title, "🔥 ALARM: Küche <1>");
  assert.equal(ntfy[0].body.priority, 5);
  assert.equal(mails.length, 1);
  const tg = extern.filter((e) => e.url.includes("telegram"));
  assert.deepEqual(tg.map((e) => e.body.chat_id), ["1", "2"]);
  assert.equal(tg[0].body.parse_mode, undefined);
});

test("Dashboard zeigt fremde Eingaben nur als Text", async () => {
  const html = await (await fetch(base)).text();
  assert.ok(html.includes("&lt;script&gt;alert(1)&lt;/script&gt;"));
  assert.ok(!html.includes("<script>"));
  assert.ok(!html.includes("googleapis"));
});
