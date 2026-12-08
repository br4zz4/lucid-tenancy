# Provisioning

Provisioning creates the schema of a new tenant.

```ruby
organization = Organization.create!(subdomain: "gama")
Lucid::Tenancy.provision(organization)
```

`organization.provision` does the same. It returns the tenant.

## How it works

The gem checks that the schema does not exist, then creates it and loads `db/tenant_schema.rb` into it, all inside one transaction. If anything fails, the schema is not created. The path of the dump is `config.tenant_schema_path` and defaults to `db/tenant_schema.rb`. The dump also records the migration versions, so the new schema starts with the right `schema_migrations`.

Provisioning an existing schema raises `Lucid::Tenancy::Error::AlreadyProvisioned`. A missing dump file raises `Lucid::Tenancy::Error::TenantNotFound` with the path.

Because the schema comes from a dump of the template, foreign keys, indexes and sequences belong to the new schema and not to the template.

## Initial data

```ruby
Lucid::Tenancy.configure do |config|
  config.after_provision = ->(tenant) { Role.create!(name: "admin") }
end
```

The hook runs after the transaction commits, inside the new tenant, so models read and write its tables. It receives the tenant.

## Dropping

```ruby
organization.drop
```

This runs `DROP SCHEMA ... CASCADE` and deletes everything in the tenant. It does not delete the tenant record.

## Renaming a tenant

```ruby
organization.rename(to: "escolamagica")
Lucid::Tenancy.rename(organization, to: "escolamagica")
```

This runs `ALTER SCHEMA ... RENAME TO` and updates the identifier column in one transaction, so every row is kept and a failure undoes both. The new identifier goes through the same validation as on creation (format and reserved names). Renaming to the current identifier does nothing.

It raises `Error::IdentifierTaken` when another tenant uses the identifier, `Error::AlreadyProvisioned` when a schema with that name already exists, and `Error::TenantActive` when called inside the tenant being renamed. Plain `update` of the identifier stays blocked.

Uniqueness is checked against the schema the identifier derives (`escola-magica` and `escola_magica` collide), but keep a unique index on the identifier column: it is what closes the race between two concurrent renames. Renaming to an identifier that derives the same schema (`escola-magica` to `escola_magica`) only updates the column. Other threads or connections that already switched to the old schema fail until they switch again. Call `rename` outside an outer transaction you may roll back: the schema rename is undone with it, but the in-memory tenant is not.

The gem does not know about DNS, certificates or allowed hosts: the app moves them. Jobs already enqueued carry the old identifier and will not find the tenant afterwards, so drain or re-enqueue them. Open Action Cable connections reconnect through the new host.

## What the dump does not represent

The dump is Rails `schema.rb` format. It covers tables, columns, indexes, foreign keys and the like. It does not represent triggers, functions or views, so a tenant provisioned from the dump will not have them. Apps that need them have to wait for the SQL dump on the [roadmap](roadmap.md). `create_schema` and `enable_extension` lines are removed from the dump, so extensions must exist in the database beforehand.

## Cost

Provisioning loads the whole schema, so its time grows with the number of tables. It runs inside the request or job that calls it. For apps that create tenants from a web form, call it from a job.

The template schema (`config.template_schema`, default `tenancy_template`) is internal. It is migrated with the tenants, and `migrate` creates it the first time and fills it with the `tenancy :tenant` migrations, then writes `db/tenant_schema.rb` from it.
