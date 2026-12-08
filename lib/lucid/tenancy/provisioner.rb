module Lucid
  module Tenancy
    # Creates and drops tenant schemas.
    #
    # A schema is created by loading the template dump (+db/tenant_schema.rb+) inside a
    # transaction, so a failed provisioning leaves nothing behind.
    module Provisioner
      module_function

      def provision(tenant)
        schema = tenant.schema_name
        raise Error::AlreadyProvisioned, "schema #{schema.inspect} already exists" if Schema.exists?(schema)

        dump = Lucid::Tenancy.configuration.tenant_schema_path
        raise Error::TenantNotFound, "template dump not found at #{dump}" unless File.exist?(dump)

        Schema.connection.transaction(requires_new: true) do
          Schema.create(schema)
          Schema.ensure_migration_tables(schema)
          Schema.with_path(schema) do
            load_dump(dump)
            Migrator.register_dumped_versions
          end
        end

        hook = Lucid::Tenancy.configuration.after_provision
        Lucid::Tenancy.with(tenant: tenant) { hook.call(tenant) } if hook
        tenant
      end

      def drop(tenant)
        Schema.drop(tenant.schema_name)
        tenant
      end

      def rename(tenant, to:)
        attribute = tenant.class.tenant_identifier
        return tenant if to.to_s == tenant[attribute].to_s

        target = Identifier.schema_for(to)
        raise Error::TenantActive, "tenant #{tenant[attribute].inspect} is the active tenant" if Lucid::Tenancy.current == tenant
        raise Error::IdentifierTaken, "#{to.inspect} is already used by another tenant" if taken?(tenant, attribute, to)
        raise Error::AlreadyProvisioned, "schema #{target.inspect} already exists" if Schema.exists?(target)

        Schema.connection.transaction(requires_new: true) do
          Schema.rename(tenant.schema_name, target)
          tenant.update_column(attribute, to.to_s)
        end
        Schema.connection.clear_query_cache
        tenant
      end

      def taken?(tenant, attribute, identifier)
        tenant.class.where.not(id: tenant.id).exists?(attribute => identifier.to_s)
      end

      def load_dump(path)
        previous = ActiveRecord::Migration.verbose
        ActiveRecord::Migration.verbose = false
        load(path)
      ensure
        ActiveRecord::Migration.verbose = previous
      end
    end
  end
end
