# Supabase

Database schema, row-level security and auth config for the app and worker. Tables follow [docs/contracts.md](../docs/contracts.md) §2.

## Layout

- `migrations/`: SQL migrations, applied in filename order. Never edit a merged migration; add a new one.
- `tests/database/`: pgTAP tests for the schema and RLS.
- `config.jsonc`: local stack config (email login enabled, no email confirmation locally).

## Run locally

Needs Docker Desktop and Node.js.

```bash
npx supabase start        # starts Postgres, Auth, API on http://127.0.0.1:54321 and applies migrations
npx supabase test db      # runs tests/database/*.test.sql
npx supabase db reset     # re-applies all migrations from scratch
npx supabase stop
```

`supabase start` prints the local API URL, anon key and service-role key for development.

## Deploy to the hosted project

```bash
npx supabase login
npx supabase link --project-ref <project-ref>
npx supabase db push      # applies new migrations to the hosted database
```

In the hosted dashboard, enable **Authentication → Providers → Email**. The URL and keys are shared privately in the team chat. Never commit them.

**Email confirmation is off on the hosted project** (#212): **Authentication → Providers → Email → Confirm email** is unchecked (`mailer_autoconfirm: true` in the Management API's auth config). A new account is signed in straight away and no confirmation email is sent, the same as the local stack. The 6-digit code template (`templates/confirmation.html`, #196) stays in the repo but is not used while confirmation is off. To turn confirmation back on, tick **Confirm email** again. Do not use `supabase config push` for this: it would also send the local `site_url` and other local settings to the hosted project.

## Access rules

| Tables | Users (`authenticated`) | Worker (`service_role`) |
|---|---|---|
| `courses`, `source_files`, `lectures`, `card_states`, `review_logs`, `quiz_attempts`, `study_plans`, `study_tasks` | read / insert / update own rows | full |
| `notes`, `flashcards`, `quiz_questions` | read own rows | full (writes them, sets `user_id`) |

- Nobody deletes rows through the API: set `deleted_at` instead (soft delete, contracts §1).
- `user_id` defaults to the logged-in user. Child rows reference parents by `(user_id, id)`, so a row can never point at another user's data.
- Anonymous (`anon`) has no access to any table.
- `server_updated_at` is set by a trigger on every insert and update and cannot be set by clients. Sync pulls use it as the cursor (contracts §1).
- `lectures`: the app cannot write worker-owned columns, and can set `status` only to `pending` or `queued` (contracts §2.3). Pushing an unchanged value is fine, so sync can upsert whole rows of its own columns.
