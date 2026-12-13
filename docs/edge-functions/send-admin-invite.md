# Optional Edge Functions for the Admins page

**Status: document only — nothing here is deployed by this repo.** The Admins
page works without these functions. They add two conveniences the database
cannot do on its own:

| Function | Adds | Needs |
| --- | --- | --- |
| `send-admin-invite` | Sends the Supabase invitation email and creates the Auth user | `SUPABASE_SERVICE_ROLE_KEY` (function secrets only) |
| `set-user-ban` | Bans / unbans the Auth user when an admin is suspended / reactivated | `SUPABASE_SERVICE_ROLE_KEY` (function secrets only) |

The service-role key must never appear in `src/`. `VITE_*` variables are inlined
into the browser bundle, so only `VITE_SUPABASE_URL` and
`VITE_SUPABASE_ANON_KEY` belong there.

## Why email is optional

`admin_invite()` stores the invitation and returns
`{ invitation_id, token, expires_at }`. `accept_admin_invitation()` matches the
signed-in user's **verified** email against the invitation, so the invitee can
sign up themselves with the same address and the session gate claims the invite
on first sign-in. Email only saves the Super Admin from contacting the person.

## `send-admin-invite`

Create `supabase/functions/send-admin-invite/index.ts`:

```ts
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": Deno.env.get("SITE_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: cors });

  const authHeader = request.headers.get("Authorization");
  if (!authHeader) return json({ error: "Missing Authorization header" }, 401);

  const url = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

  // Caller-scoped client: admin_invite() checks the Super Admin role in Postgres.
  const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false },
  });

  const { email, fullName, permissions } = await request.json();
  const { data: invitation, error } = await caller.rpc("admin_invite", {
    p_email: email,
    p_full_name: fullName ?? null,
    p_permissions: permissions ?? null,
  });

  if (error) return json({ error: error.message }, error.code === "42501" ? 403 : 400);

  // Service-role client: only used after the RPC proved the caller is a Super Admin.
  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
  const origin = Deno.env.get("SITE_ORIGIN") ?? "http://localhost:5173";
  const { error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
    data: { full_name: fullName ?? email.split("@")[0] },
    redirectTo: `${origin}/`,
  });

  if (inviteError) {
    // Roll the invitation back so the Super Admin can retry cleanly.
    await caller.rpc("admin_revoke_invitation", {
      p_id: invitation.invitation_id,
      p_reason: `invite email failed: ${inviteError.message}`,
    });
    return json({ error: inviteError.message }, 502);
  }

  return json(invitation);
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}
```

Then wire it in the invite dialog instead of calling `admin_invite` directly:

```ts
await supabase.functions.invoke("send-admin-invite", {
  body: { email, fullName, permissions: [...selected] },
});
```

Secrets to set (`supabase secrets set ...`): `SITE_ORIGIN` =
`https://zytuna-knowledge-club-7fbx.vercel.app`. `SUPABASE_URL`,
`SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` are provided by the platform.

Invite emails are sent by Supabase Auth, so **Authentication → URL Configuration**
must allow the `redirectTo` origin and the project's SMTP must be configured.

## `set-user-ban`

Create `supabase/functions/set-user-ban/index.ts`:

```ts
import { createClient } from "jsr:@supabase/supabase-js@2";

Deno.serve(async (request) => {
  const authHeader = request.headers.get("Authorization");
  if (!authHeader) return Response.json({ error: "Missing Authorization" }, { status: 401 });

  const url = Deno.env.get("SUPABASE_URL")!;
  const { userId, status, reason } = await request.json();

  const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false },
  });

  // The database decides whether this caller may change anyone's status.
  const { error } = await caller.rpc("admin_set_status", {
    p_user_id: userId,
    p_status: status,
    p_reason: reason ?? null,
  });
  if (error) return Response.json({ error: error.message }, { status: error.code === "42501" ? 403 : 400 });

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  // "none" lifts a ban; 100 years is the documented way to ban with this API.
  const { error: banError } = await admin.auth.admin.updateUserById(userId, {
    ban_duration: status === "suspended" ? "876000h" : "none",
  });
  if (banError) return Response.json({ error: banError.message }, { status: 502 });

  return Response.json({ ok: true });
});
```

The order matters: the RPC runs first, so a caller who is not a Super Admin
never reaches the service-role client. If the ban call fails, the profile status
has already changed, which is the safer failure — access is closed either way.

## If you skip both functions

Unchanged behaviour, and the acceptance criteria still hold: invites are claimed
by verified email, and suspension closes every RLS policy through
`current_role_name()` even though the Auth user can still sign in.
