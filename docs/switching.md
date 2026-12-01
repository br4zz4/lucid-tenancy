# Switching tenants

Switching changes the PostgreSQL `search_path` of the current connection. The tenant schema comes first and the shared schema second, so tenant tables win and shared tables are still reachable.

## with

```ruby
Lucid::Tenancy.with(tenant: alfa) { Student.count }
Lucid::Tenancy.with(tenant: "beta") { Student.count }
```

The tenant is a record or its identifier. The block runs in that schema and returns its own value. The previous schema is restored when the block ends, including when it raises. `with` without a block raises `ArgumentError`.

Blocks nest. The inner block restores the outer tenant, not the shared schema.

## shared

```ruby
Lucid::Tenancy.shared { Organization.count }
```

The block runs with only the shared schema on the path. Tenant tables are not found there. `with(tenant: nil)` is the same thing.

## set

```ruby
Lucid::Tenancy.set(tenant: alfa)
Student.count
Lucid::Tenancy.set(tenant: nil)
```

`set` switches until the next `set`. It returns the new tenant. Use it in consoles, scripts and the middleware. In application code prefer `with`, which cannot forget to switch back. `set(tenant: x) { }` with a block behaves like `with`.

## current

```ruby
Lucid::Tenancy.current         # => #<Organization subdomain: "alfa"> or nil
Lucid::Tenancy.current_scope   # => :tenant or :shared
```

`current` is the tenant record, or `nil` in the shared schema. The state is per thread and per fiber.

## Entering tenants

`Lucid::Tenancy.tenants` is the tenant model's relation (`tenant_class.all`): no order, and reading it never switches schema. Its `each` is Active Record's, so it only walks the records.

```ruby
Lucid::Tenancy.tenants.where(active: true).to_a
```

To run code inside tenants, use the tenant model:

```ruby
organization.within { Student.count }                    # same as Lucid::Tenancy.with(tenant: organization)

Organization.within_each { |tenant| Student.count }      # keeps going when a tenant fails
Organization.within_each! { |tenant| Student.count }     # stops at the first failure and raises it
Organization.where(active: true).within_each(batch_size: 100) { |tenant| ... }
Organization.within_each!.map { |tenant| [tenant.subdomain, Student.count] }.to_h
```

`within_each` and `within_each!` load the tenants with `find_each` (primary key order, in batches; `batch_size:`, `start:` and `finish:` are accepted) and respect the scope of the relation they are called on. The block runs in the schema of each tenant, `Lucid::Tenancy.current` is that tenant, and the previous schema is restored afterwards, even on error.

`within_each` rescues `StandardError` per tenant, logs it at `error` level and moves on. It returns a Hash of tenant to exception, empty when nothing failed. `Interrupt` and other non-`StandardError` exceptions still propagate. `within_each!` returns `nil` and raises the original exception of the first failure; the next tenants do not run.

Without a block both return an Enumerator that keeps the scope and runs the block of `map`, `select` and `find` inside each tenant. With `within_each`, a tenant that fails is left out of the result. Use the Enumerator only through internal iteration (`map`, `select`, `find`): stepping it with `next` leaves the connection in the tenant's schema until it finishes.

## Shared and tenant tables

```ruby
class Plan < ApplicationRecord
  tenancy :shared
end
```

`tenancy :shared` sets the table name to `public.plans` (the shared schema from `config.shared_schema`), so the model reads the same table whatever the current tenant is. The default is `tenancy :tenant`. `tenancy` with any other value raises `ArgumentError`. `Plan.shared_table?` and `Plan.tenant_table?` tell them apart.

## Connections

When a connection goes back to the pool, its `search_path` is reset to the shared schema, and when one is checked out inside a tenant, the path is applied again. A tenant never leaks to the next user of a connection.
