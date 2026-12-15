import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";
import { timingSafeEqual } from "node:crypto";
import { Buffer } from "node:buffer";

function secret(name: string) {
  const value = Deno.env.get(name);
  if (!value) throw new Error("Missing " + name);
  return value;
}
const token = Buffer.from(secret("IL_PUSH_TOKEN"));
const db = createClient(secret("SUPABASE_URL"), secret("SUPABASE_SERVICE_ROLE_KEY"), {
  auth: { persistSession: false, autoRefreshToken: false }
});
webpush.setVapidDetails(secret("IL_PUSH_CONTACT"), secret("IL_PUSH_PUBLIC"), secret("IL_PUSH_PRIVATE"));

async function deliver(row: any) {
  let code = 0;
  try {
    const req = webpush.generateRequestDetails(
      { endpoint: row.endpoint, keys: row.keys },
      JSON.stringify({ id: row.notice_id, title: row.title, job: row.job }),
      { TTL: 3600, urgency: "high" }
    );
    const res = await fetch(req.endpoint, {
      method: "POST", headers: req.headers, body: req.body,
      redirect: "error", signal: AbortSignal.timeout(8000)
    });
    code = res.status;
    await res.body?.cancel();
  } catch {
    console.error("push transport failure", row.job);
  }
  if (code >= 300) console.error("push status", row.job, code);
  const {error} = await db.rpc("il_push_finish", {job:row.job,attempt:row.attempt,code});
  if (error) throw Error("Could not save result");
}

Deno.serve(async request => {
  const supplied = Buffer.from(request.headers.get("x-il-token") || "");
  if (request.method !== "POST" || supplied.length !== token.length || !timingSafeEqual(supplied,token))
    return new Response(null,{status:403});
  const {data,error} = await db.rpc("il_push_take");
  if (error) return new Response(null,{status:500});
  let failed = false;
  for (let i=0;i<data.length;i+=10) {
    const results = await Promise.allSettled(data.slice(i,i+10).map(deliver));
    if (results.some(r=>r.status==="rejected")) failed=true;
  }
  return Response.json({processed:data.length},{status:failed?500:200});
});
