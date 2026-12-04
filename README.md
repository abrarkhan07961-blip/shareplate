# SharePlate — Supabase setup

The GitHub Pages frontend uses Supabase Auth and Postgres. No server or service-role key is placed in the browser.

## 1. Create a Supabase project
Create a project at https://supabase.com/.

## 2. Create the database tables
Open **SQL Editor** in your Supabase project and run the complete contents of `supabase-schema.sql`. Row Level Security policies are included.

## 3. Add the public project credentials
Open **Project Settings → API**. Copy the Project URL and the anon/public (or publishable) key. Edit `supabase-config.js` and replace both placeholders. Never use the service_role/secret key in this public repository.

## 4. Enable email authentication
In **Authentication → Providers**, enable Email. Configure the Site URL and redirect URL to your GitHub Pages URL:

`https://abrarkhan07961-blip.github.io/shareplate/`

If email confirmation is enabled, users must confirm their email before signing in.

## Features
- Email sign-up, sign-in and sign-out
- Persistent food donations in Postgres
- Persistent shelter/NGO directory
- Authenticated food pickup requests
- Impact counts from real database records
- Row Level Security on all tables

## Important notes
- This frontend uses the Supabase anon/public key, protected by database RLS. Do not add a service-role key.
- A claim is recorded as a pickup request; approval/dispatch workflows and email/SMS notifications are future enhancements.
- The impact meal count currently represents number of claims, not individual plates served. It is deliberately not presented as a verified meals-served total.
- Supabase credentials are not included in this commit. Complete steps 1–4 before testing live data.
