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
        source = tenant.schema_name
        raise Error::TenantActive, "tenant #{tenant[attribute].inspect} is the active tenant" if active?(tenant, source)
        raise Error::IdentifierTaken, "#{to.inspect} is already used by another tenant" if taken?(tenant, attribute, to, target)
        raise Error::NotProvisioned, "schema #{source.inspect} does not exist" unless Schema.exists?(source)
        raise Error::AlreadyProvisioned, "schema #{target.inspect} already exists" if target != source && Schema.exists?(target)

        persist_rename(tenant, attribute, to.to_s, source, target)
        Schema.connection.clear_query_cache
        tenant
      end

      def persist_rename(tenant, attribute, identifier, source, target)
        Schema.connection.transaction(requires_new: true) do
          Schema.rename(source, target) unless target == source
          updated = tenant.class.unscoped.where(tenant.class.primary_key => tenant.id).update_all(attribute => identifier)
          raise Error::TenantNotFound, "tenant #{tenant.id.inspect} no longer exists" unless updated == 1
        end
        tenant[attribute] = identifier
        tenant.send(:clear_attribute_change, attribute)
      end

      def active?(tenant, source)
        current = Lucid::Tenancy.current
        current == tenant || (current.respond_to?(:schema_name) && current.schema_name == source)
      end

      def taken?(tenant, attribute, identifier, target)
        column = tenant.class.connection.quote_column_name(attribute)
        others = tenant.class.unscoped.where.not(tenant.class.primary_key => tenant.id)
        others.exists?(attribute => identifier) ||
          others.exists?(["lower(replace(btrim(#{column}), '-', '_')) = ?", target])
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
