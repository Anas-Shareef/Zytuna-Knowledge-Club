# Optional Edge Functions for the Admins page

**Status: document only — nothing here is deployed by this repo.** The page works
without these functions.

| Function | Purpose | Needs |
| --- | --- | --- |
| `create-admin-account` | Alternative to block 10: creates the Auth user with Supabase's Admin API instead of a SQL insert | `SUPABASE_SERVICE_ROLE_KEY` (function secret only) |
| `set-user-ban` | Bans / unbans the Auth user when an admin is suspended / reactivated | `SUPABASE_SERVICE_ROLE_KEY` (function secret only) |

The service-role key must never appear in `src/`. `VITE_*` variables are inlined
into the browser bundle, so only `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`
belong there.

## How accounts are created today

`docs/db/supabase-sql/10_admin_accounts.sql` defines `admin_create_account()`, a
Super-Admin-only security-definer function that inserts the `auth.users` row (bcrypt
password, confirmed email), the `auth.identities` row, the `admin/active` profile and
the permissions, then writes one audit row — all in one transaction. No deploy step
and no service-role key in the browser.

The trade-off is that it writes GoTrue's tables directly rather than calling the
Admin API. If you would rather use the supported API, deploy the function below and
point the “Add admin” dialog at it.

## `create-admin-account`

Create `supabase/functions/create-admin-account/index.ts`:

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
  const { email, fullName, password, permissions } = await request.json();

  // Caller-scoped client: the database decides whether this caller is allowed.
  const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false },
  });

  // Cheap pre-check so a non-Super-Admin never reaches the service-role client.
  const { error: denied } = await caller.rpc("assert_super_admin");
  if (denied) return json({ error: denied.message }, 403);

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });

  const { data: created, error } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { full_name: fullName ?? email.split("@")[0] },
  });
  if (error) return json({ error: error.message }, error.status === 422 ? 409 : 400);

  // Reuse the audited, permission-aware path: admin_grant() upserts the profile
  // and replaces the permission set.
  const { error: grantError } = await caller.rpc("admin_grant", {
    p_user_id: created.user.id,
    p_permissions: permissions ?? null,
    p_reason: "Created from the Admins page",
  });

  if (grantError) {
    // Do not leave an Auth user with no profile behind.
    await admin.auth.admin.deleteUser(created.user.id);
    return json({ error: grantError.message }, 400);
  }

  return json({ user_id: created.user.id, email });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}
```

If you deploy it, replace `adminRepo.createAccount` in
`src/lib/admins-repositories.ts` with `supabase.functions.invoke("create-admin-account", …)`
and stop granting `admin_create_account` to `authenticated`.

Secrets: `supabase secrets set SITE_ORIGIN=https://zytuna-knowledge-club-7fbx.vercel.app`.
`SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` are provided by
the platform.

## `set-user-ban`

Suspension already closes access in the database: `current_role_name()` returns
`member` unless the profile is `active`. This function additionally stops the
password from working at all.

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

The order matters: the RPC runs first, so a caller who is not a Super Admin never
reaches the service-role client. If the ban call fails, the profile status has
already changed, which is the safer failure — access is closed either way.

## If you skip both functions

Unchanged behaviour, and the acceptance criteria still hold: accounts are created
by `admin_create_account()`, and suspension closes every RLS policy through
`current_role_name()` even though the Auth user can still sign in.
