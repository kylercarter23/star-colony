# Star Colony

Space-themed, Evony-style multiplayer strategy game. Mobile-first web app on GitHub Pages, wrapped for iOS with Capacitor, backed by Supabase.

## Setup
1. Supabase: create a project, open SQL Editor, run `supabase/schema.sql`.
2. Supabase > Authentication > Providers > Email: for easy testing, turn off "Confirm email".
3. GitHub repo > Settings > Secrets and variables > Actions > **Variables**: add `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` (public anon key only, never service_role).
4. Settings > Pages > Source: GitHub Actions. Re-run the workflow.

## iOS app
Needs a Mac with Xcode and an Apple Developer account.
```
npm install
npx cap add ios
npm run ios
```

## Servers
Each server is a row in `worlds` (500 players max). `join_world` opens a new server automatically when all are full.
