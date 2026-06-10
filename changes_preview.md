## Planned Changes

1. `resources/lang/it/backend.php`
   - Add `'skin_front_clients' => 'Skin Front Clients',` so the sidebar link and page heading render a real label instead of the bare key (Scenarios: "Sidebar entry is visible…", "Index page lists existing…"). `backend.global_settings` is also missing from this file, but adding it is out of scope.

2. `app/Services/Skins/SkinOauthClientService.php`
   - Change `createOauthClientForSkin` return type from `void` to `\Laravel\Passport\Client` and `return $client;` after the `attach`. CLI command ignores the return so it remains functional (Scenario: "CLI command remains functional and equivalent").
   - **Why:** lets the controller use the freshly-returned model (which always carries the plaintext secret, regardless of whether Passport hashing is later enabled) instead of re-querying the DB and risking a hashed value (Scenario: "Successfully create a new skin-front OAuth client").

3. `app/Http/Controllers/Admin/SkinFrontClientsController.php`
   - Capture the return value of `createOauthClientForSkin` and use it (`$created->id`, `$created->plainSecret ?? $created->secret`) instead of the post-insert re-query. Remove the `$skin->passportClient()->where(...)->first()` block.
   - **Why:** robust plaintext-secret exposure; tied to the "one-time banner shows plaintext secret" scenario.

## New Files
None. Everything else (controller, view, routes, sidebar entry) already exists on `PQPL-2838` and matches the Gherkin.

## Files Untouched but Read
- `app/Console/Commands/CreateSkinFrontClient.php` — confirmed CLI keeps working after service signature change (return value ignored).
- `app/Repositories/PassportClientTypeCredentialsRepository.php` — returns vendor `Client` directly; safe to bubble up.
- `resources/views/admin/skin-front-clients/index.blade.php` — already implements the banner with copy buttons, the collapsible create form with `password` disabled, and the clients table.
- `resources/views/admin/includes/layout/sidebar.blade.php` — new entry is correctly inside the `@if ($can_view_global_settings)` block, matching the Gherkin "same permission-gated block" requirement.
- `routes/admin.php` — routes `admin.skin_front_clients.index` (GET) and `admin.skin_front_clients.store` (POST) confirmed wired.
- `composer.json` (`laravel/passport: ^10.4`) — hashing is opt-in and not enabled in `app/`, so today re-query would also return plaintext; the service-return fix is forward-proofing rather than a present bug.

## Open Questions
1. **Authorization policy (flagged in plan + Gherkin TODO).** Controller currently calls `authorize('viewAny'/'create', Setting::class)`. The Gherkin explicitly leaves this as a reviewer decision. Keep as-is for now and surface to Reviewer, or do you want a dedicated gate/ability for OAuth client management in this PR?
2. **Italian `backend.global_settings` is also missing** in `resources/lang/it/backend.php` (it currently renders as a bare key today). Add it alongside `skin_front_clients`, or leave untouched to keep scope tight? Default: leave untouched.
3. **No automated tests are part of this scaffold.** Scenarios are listed but no feature test file exists. Add a Feature test covering the index/store paths, or defer to QA's manual smoke test per the plan?
