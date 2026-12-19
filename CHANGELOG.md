# Changelog

## 0.8.0

- `config.tenant_host_suffix` (default `nil`): tenants live at flat hosts `<identifier><suffix>` (e.g. `"-staging.example.com"` gives `alfa-staging.example.com`). The identifier cannot contain a dot, and with a suffix only those hosts resolve a tenant.
- `Resolver.outside_base_domain?` accepts the flat hosts under `strict_base_domain`.
- `Hosts.allowed` adds a regexp for the flat hosts, `Hosts.host_for(identifier)` is new, and `Hosts.url_options_for` uses it.
- Without the option nothing changes.

## 0.7.0

- Active tenants: `config.active_scope` (`->(relation) { relation.where(...) }`, default `nil`: every tenant is active) defines which tenants are active. `Tenant.active` returns them and `Lucid::Tenancy.active?(tenant)` answers for one.
- `within_each` and `within_each!` now visit only the active tenants; `include_inactive: true` visits all of them.
- `config.on_inactive_tenant` (`->(env, tenant) { rack_response }`) answers a request whose tenant exists but is not active; by default it answers as `on_missing_tenant`. An inactive tenant is never set as the current one.
- `Lucid::Tenancy.tenants`, `Lucid::Tenancy.with(tenant:)` and the migrator keep covering every tenant, active or not.

## 0.6.0

- `Lucid::Tenancy.rename(tenant, to:)` and `tenant.rename(to:)` rename the identifier and the schema in one transaction (`ALTER SCHEMA ... RENAME TO`), keeping every row.
- New errors `Error::IdentifierTaken` and `Error::TenantActive`; `Error::AlreadyProvisioned` is also raised when the target schema exists.
- Enqueued jobs keep the old identifier: drain or re-enqueue them after a rename.

## 0.5.0

- Breaking: `Lucid::Tenancy` is no longer `Enumerable`; `each`, `map`, `find`, `select`, `first`, `count`, `size`, `to_a` and the rest are gone from it, and `Lucid::Tenancy::Collection` is removed.
- `Lucid::Tenancy.tenants` returns the tenant model's relation (no order, never switches schema).
- `tenant.within { }` runs a block in that tenant's schema.
- `Organization.within_each { }` runs the block inside each tenant (primary key order, scope respected, `batch_size:`, `start:`, `finish:`), logs the failures and keeps going, and returns `{tenant => exception}`.
- `Organization.within_each! { }` does the same but stops at the first failure and raises it. Both return a scope-preserving Enumerator without a block.
- Migrations and `lucid:tenancy:baseline` read the tenant list through `tenants`, without switching schema per tenant.

Upgrading from 0.4.0:

| 0.4.0 | 0.5.0 |
|---|---|
| `Lucid::Tenancy.each { \|t\| ... }` | `Organization.within_each! { \|t\| ... }` (stops on error, as before) or `within_each` (keeps going and returns the failures) |
| `Lucid::Tenancy.map/select/find { ... }` | `Organization.within_each!.map/select/find { ... }` |
| `Lucid::Tenancy.to_a` / `.count` / `.size` / `.first` | `Lucid::Tenancy.tenants.to_a` / `.count` / `.size` / `.first` |
| `Lucid::Tenancy.count { \|t\| ... }` | `Organization.within_each!.count { \|t\| ... }` |
| `Lucid::Tenancy.with(tenant: org) { }` | unchanged; `org.within { }` is the shortcut |

## 0.4.0

- `Lucid::Tenancy.health(tenant)` returns a `Health` of the tenant schema against the template: `provisioned?`, `missing_tables`, `extra_tables`, `column_drift` (table, column, expected and actual type), `pending_versions` and `ok?`. It reads the catalog only.
- `Lucid::Tenancy.migrate(tenant)` runs the pending `tenancy :tenant` migrations in that one tenant schema; `Error::NotProvisioned` when the schema does not exist.
- `Lucid::Tenancy.pending(tenant:)` returns the pending versions of one tenant; without `tenant:` it still returns the Hash per schema.

Upgrading from 0.3.0: bump the tag and `bundle install`. Nothing changes until you call the new methods.

## 0.3.0

- `Migrator.rollback(to: version)` and `db:rollback VERSION=<n>` (also `lucid:tenancy:rollback`): roll back every applied migration newer than `version`, newest first, each in the schemas it belongs to. It is the way back to the schema of a release, which `STEP` could not express. `to:` wins over `steps:`; a non-numeric `VERSION` aborts.

## 0.2.2

- Boot guard: refuses a primary database host that names a connection pooler (`-pooler`), because transaction-mode pooling loses the `search_path` and can serve another tenant's schema ([Connection pooling](docs/pooling.md)). `config.allow_pooled_connection` opts out. Fixes #1.

## 0.2.1

- `db:migrate` and `db:rollback` write the schema dumps only when `ActiveRecord.dump_schema_after_migration` is on (`Lucid::Tenancy.dump_schemas`); in production the dumps were generated and thrown away, costing a lot of queries on a remote database.

## 0.2.0

- Rubocop cop `Lucid/Tenancy/BlankLineAfterDeclaration` (`require: lucid/tenancy/rubocop`); rubocop stays out of the gem's dependencies.
- `Lucid::Tenancy.pending` and `Lucid::Tenancy.pending?`.
- Config `ignored_identifiers` and `strict_base_domain`.
- `db:migrate` and `db:rollback` dump only the primary database schema (`db:schema:dump:primary`) instead of every configured database.
- `Lucid::Tenancy::Hosts.allowed` and `Hosts.url_options_for` ([Hosts and URLs](docs/hosts.md)); `Tenant#tenant_identifier`.

## 0.1.6

- A freshly provisioned tenant now records every `tenancy :tenant` migration up to the dump's version in its `schema_migrations` (`Migrator.register_dumped_versions`); before, only the shared ones were recorded and the next `db:migrate` tried to re-run them.

## 0.1.5

- Switching the `search_path` now clears the Active Record query cache, so the same SQL in another tenant is never answered from the previous tenant's cached result (requests, jobs and `rails runner` run with the query cache on).

## 0.1.4

- Fixed `ConnectionNotDefined` during `db:schema:dump`: the primary pool check no longer needs a connected `ActiveRecord::Base` (`Lucid::Tenancy.primary_db_name`).

## 0.1.3

- Action Cable runs each command inside `around_command`, so the tenant is restored even when the command raises and never leaks from a previous one.
- The PostgreSQL adapter reapplies the tenant `search_path` on `reconnect!`/`verify!`; the checkout callback only touches the primary pool, never cache or cable.
- `rollback` ignores versions in a schema that its migration context does not know (orphan versions no longer raise `UnknownMigrationVersionError`).
- `db:prepare` also runs the tenant-aware migrator (existing and new databases) and refreshes the tenant dump. `ActiveRecord::Migration.check_all_pending!` and `maintain_test_schema!` still see only the shared schema; use `lucid:tenancy:status` for tenants.
- `serialize` of an Active Job uses its origin tenant; the shared-only migration filter applies only to the primary database.
- `Lucid::Tenancy::ActionCable` and `Lucid::Tenancy::RSpec` are autoloaded.
- The middleware never raises while closing the body and skips a redundant `SET` when already in the shared schema.
- `baseline` also seeds a `schema_migrations` that exists but is empty.

## 0.1.2

- Provisioning records versions in the tenant schema; a tenant without `schema_migrations` must be baselined (`lucid:tenancy:baseline`); the middleware always clears the tenant; `rollback` counts steps over all migrations; Active Job `perform_now` keeps its origin tenant; `db:migrate:*` tasks are tenancy-aware.

## 0.1.1

- Migrations are recorded in the schema they ran in (each tenant and the template get their own `schema_migrations`); the rake tasks load the Rails config correctly.

## 0.1.0

- `Lucid::Tenancy.with(tenant:)`, `shared`, `set(tenant:)`, `current` and `current_scope`, backed by per-thread and per-fiber state and a `search_path` that is reset when a connection returns to the pool.
- Enumerable over tenants: `each`, `map`, `find`, with `count`, `size` and `to_a` that do not switch schema.
- `tenancy :shared | :tenant` on models, migrations and Active Job classes.
- `Lucid::Tenancy::Tenant` concern, `tenant_identifier`, `config.tenant_model`, identifier validation and reserved names.
- `Lucid::Tenancy.provision` and `drop`, loading `db/tenant_schema.rb` in a transaction, with the `after_provision` hook.
- Tenant-aware migrations: `db:migrate` and `db:rollback` run shared migrations once and tenant migrations in the template and every tenant. `lucid:tenancy:migrate`, `rollback`, `status`, `dump` and `check` tasks.
- Rack middleware with `base_domain`, `resolver`, `shared_paths`, `on_missing_tenant` and `trusted_proxies`.
- Active Job carries the tenant. `Lucid::Tenancy::ActionCable` identifies the tenant of a connection.
- `Lucid::Tenancy::Minitest` and `lucid/tenancy/rspec` test helpers.
- `rails g lucid:tenancy:install`.
- Errors under `Lucid::Tenancy::Error`.
