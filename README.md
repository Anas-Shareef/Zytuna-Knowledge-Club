# Welcome to your Lovable project

This project was built with [Lovable](https://lovable.dev).

## Build with Lovable

Open your project in the [Lovable editor](https://lovable.dev) and keep building.

- **Ship faster**: describe what you want to build and Lovable handles the code.
- **Stay in sync**: connect the project to GitHub and every change made in Lovable is committed straight to your repository.
- **Full ownership**: this code is yours. Push to your repository and your changes sync back into Lovable, ready for your next prompt.

## Development

Prefer working locally? You need Node.js and npm — [install with nvm](https://github.com/nvm-sh/nvm#installing-and-updating).

```sh
git clone <this-repository-url>
cd <repository-name>
npm i
npm run dev
```

## Connect Supabase

1. Install the SQL files in [`docs/db/supabase-sql/README.md`](docs/db/supabase-sql/README.md), in the listed order (blocks `01`–`10`). Block `07_api_grants_rls.sql` is the API access fix: if a page reports `permission denied for table ...` (a 403 in the browser), that block was not run. Block `08_access_hardening.sql` replaces block 7's blanket grants with per-table and per-function allow-lists. Block `09_admins_dynamic.sql` adds the Admins page schema and RPCs, and block `10_admin_accounts.sql` adds direct account creation; re-run `08` → `09` → `10` in that order whenever `08` is re-run.
2. Copy `.env.example` to `.env.local` and add the Supabase **Project URL** (`https://<project-ref>.supabase.co`, not the REST URL) and the **anon/publishable** key. Never use `service_role` in this app.
3. Create the first user in **Supabase Authentication**, then add their user UUID to `public.profiles` with the `super_admin` role, using the SQL in the database installation guide. Block `09` then protects that last Super Admin with a trigger. Every later admin can be added from the Admins page.
4. Restart `npm run dev` and sign in from the app.

The seven Super Admin money pages (`transactions`, `wallets`, `approvals`, `chit`, `emergency`, `zythuna`, and `expenses`) use live Supabase queries and database RPCs. With no environment variables, they show an explicit Demo-mode connection message and no financial fixture rows.

## Super Admin › Admins

`/super-admin/admins` is live against blocks `07`–`10`: a database-backed roster, **direct account creation** (email, name, generated temporary password, per-module permission checkboxes — no invitation email), permission editing, suspend/reactivate, remove rights, promote a member, and an audit panel. Every action is a security-definer RPC that re-checks the caller, so a non-Super-Admin gets `42501` even if they open the URL directly; the UI gate is convenience only.

Account creation happens inside Postgres (`admin_create_account()`), which keeps the service-role key out of the browser. The temporary password is shown once; reset it from Supabase → Authentication → Users if it is lost. Auth bans on suspend and the Admin API alternative are optional Edge Functions (see [`docs/edge-functions/optional-functions.md`](docs/edge-functions/optional-functions.md)); the page works without them.

Requirement mapping, deviations from the PRD, and the manual acceptance test are in [`docs/admins-page.md`](docs/admins-page.md).

Requirement mapping, deviations from the PRD, and the manual acceptance test are in [`docs/admins-page.md`](docs/admins-page.md).

## Deploy to Vercel

The build is configured for Vercel: `vite.config.ts` pins the Nitro preset to `vercel` (`nitro: { preset: "vercel" }`), so `npm run build` emits a Vercel Build Output API bundle under `.vercel/output/`. Connect this repository to your Vercel project (for example `zytuna-knowledge-club`) and Vercel will run the build.

To connect Supabase to the Vercel deployment:

1. In the Supabase project, open **Project Settings → API** and copy the **Project URL** (format `https://<project-ref>.supabase.co`, with no `/rest/v1` path) and the **anon/publishable key**.
2. In the Vercel project, open **Settings → Environment Variables** and add:
   - `VITE_SUPABASE_URL` = the Supabase Project URL (for Production, Preview, and Development)
   - `VITE_SUPABASE_ANON_KEY` = the Supabase anon/publishable key (same environments)
3. Redeploy the Vercel project (or trigger a redeploy) so the new variables are picked up.

Never put the `service_role` key in these variables; the app must use the anon key so Supabase RLS and the security-definer RPCs stay in control.

## Quality gate

`.github/workflows/ci.yml` runs `npm ci`, `npx tsc --noEmit`, `npm run test` and `npm run build` on every push to `main` and every pull request. The build runs without Supabase env vars on purpose: the app must still build and show demo mode when `VITE_SUPABASE_URL` is missing.

The Phase 0 audit (2026-12-11) is in [`docs/audit/phase-0.md`](docs/audit/phase-0.md): what is observed vs. reported vs. unknown, the RLS/grant/function findings, and the live checklist to run once a Super Admin session exists.

## Built with

- TanStack Start
- TypeScript
- React
- Tailwind CSS
