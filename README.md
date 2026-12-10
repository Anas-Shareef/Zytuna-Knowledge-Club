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

1. Install the SQL files in [`docs/db/supabase-sql/README.md`](docs/db/supabase-sql/README.md), in the listed order.
2. Copy `.env.example` to `.env.local` and add the Supabase Project URL and **anon/publishable** key. Never use `service_role` in this app.
3. Create the first user in **Supabase Authentication**, then add their user UUID to `public.profiles` with the `super_admin` role, using the SQL in the database installation guide.
4. Restart `npm run dev` and sign in from the app.

The seven Super Admin money pages (`transactions`, `wallets`, `approvals`, `chit`, `emergency`, `zythuna`, and `expenses`) use live Supabase queries and database RPCs. With no environment variables, they show an explicit Demo-mode connection message and no financial fixture rows.

## Built with

- TanStack Start
- TypeScript
- React
- Tailwind CSS
