require "active_support"
require "active_support/core_ext"
require "active_support/isolated_execution_state"
require "active_record"

require "lucid/tenancy/version"
require "lucid/tenancy/errors"
require "lucid/tenancy/configuration"
require "lucid/tenancy/state"
require "lucid/tenancy/identifier"
require "lucid/tenancy/model"
require "lucid/tenancy/connection_extension"
require "lucid/tenancy/schema"
require "lucid/tenancy/template"
require "lucid/tenancy/tenant"
require "lucid/tenancy/provisioner"
require "lucid/tenancy/migration"
require "lucid/tenancy/migrator"
require "lucid/tenancy/health"
require "lucid/tenancy/shared_only_migrations"
require "lucid/tenancy/schema_dump"
require "lucid/tenancy/resolver"
require "lucid/tenancy/hosts"
require "lucid/tenancy/pooled_connection_guard"
require "lucid/tenancy/middleware"
require "lucid/tenancy/active_job_extension"
require "lucid/tenancy/minitest"

module Lucid
  module Tenancy
    autoload :ActionCable, "lucid/tenancy/action_cable"
    autoload :RSpec, "lucid/tenancy/rspec"
  end
end

module Lucid
  # Multi-tenancy on PostgreSQL: one schema per tenant, inside the same database.
  #
  # @example
  #   Lucid::Tenancy.with(tenant: school) { Student.count }
  #   Lucid::Tenancy.shared { Organization.count }
  module Tenancy
    class << self
      # @return [Lucid::Tenancy::Configuration]
      def configuration
        @configuration ||= Configuration.new
      end

      # Yields the global configuration.
      #
      # @yieldparam config [Lucid::Tenancy::Configuration]
      def configure
        yield configuration
        configuration
      end

      # Restores the default configuration.
      def reset_configuration!
        @configuration = Configuration.new
        @registered_tenant_model = nil
      end

      # Runs the block in the schema of +tenant+ and restores the previous schema afterwards, even on error.
      #
      # @param tenant [#schema_name, String, Symbol, nil] the tenant, or +nil+ for the shared schema
      # @return the value of the block
      def with(tenant:)
        raise ArgumentError, "with needs a block" unless block_given?

        previous = State.tenant
        activate(resolve(tenant))
        yield
      ensure
        activate(previous) if defined?(previous)
      end

      # Runs the block in the shared schema.
      def shared(&block)
        with(tenant: nil, &block)
      end

      # Switches to +tenant+ until the next +set+. With a block it behaves like +with+.
      #
      # @param tenant [#schema_name, String, Symbol, nil] +nil+ goes back to the shared schema
      def set(tenant:, &block)
        return with(tenant: tenant, &block) if block

        activate(resolve(tenant))
        State.tenant
      end

      # @return [Object, nil] the current tenant, or +nil+ in the shared schema
      def current
        State.tenant
      end

      # @return [Symbol] +:tenant+ or +:shared+
      def current_scope
        State.tenant ? :tenant : :shared
      end

      # Creates the schema of +tenant+ from the template dump, inside a transaction.
      #
      # @raise [Error::AlreadyProvisioned] the schema already exists
      def provision(tenant)
        Provisioner.provision(tenant)
      end

      # Marks a tenant schema that has no version table as in sync with the template: creates its
      # +schema_migrations+ with the template's versions, so those migrations are not run again.
      # Check first that the schema really matches the template.
      def baseline(tenant)
        schema = tenant.respond_to?(:schema_name) ? tenant.schema_name : tenant.to_s
        Schema.ensure_migration_tables(schema, seed_from: Template.schema)
        schema
      end

      # @param tenant [#schema_name, String, Symbol, nil] when given, only that tenant is looked at
      # @return [Hash{String => Array<Integer>}, Array<Integer>] pending migration versions per schema
      #   (see {Migrator.pending}), or the pending versions of +tenant+
      def pending(tenant: nil, **options)
        return Migrator.pending(**options) unless tenant

        Migrator.pending(schema: resolve(tenant).schema_name, **options)
      end

      # @return [Boolean] whether any schema has a pending migration
      def pending?(...)
        pending(...).values.any?(&:any?)
      end

      # How far the schema of +tenant+ is from the template. Reads the catalog only.
      #
      # @return [Health]
      def health(tenant, paths: Migrator.default_paths)
        Health.inspect_schema(resolve(tenant).schema_name, paths: paths)
      end

      # Runs the pending +tenancy :tenant+ migrations in the schema of +tenant+ and nowhere else.
      #
      # @raise [Error::NotProvisioned] the schema of the tenant does not exist
      def migrate(tenant, paths: Migrator.default_paths)
        Migrator.migrate_tenant(resolve(tenant).schema_name, paths: paths)
      end

      # Writes the template dump and the primary schema dump, the way +db:migrate+ and
      # +db:rollback+ do when +config.active_record.dump_schema_after_migration+ is on.
      def dump_schemas
        Rake::Task["lucid:tenancy:dump"].invoke
        dump_task = %w[db:schema:dump:primary db:schema:dump].find { |name| Rake::Task.task_defined?(name) }
        Rake::Task[dump_task].invoke if dump_task
      end

      # @return [Boolean] whether the schema of +tenant+ exists
      def provisioned?(tenant)
        Schema.exists?(tenant.schema_name)
      end

      # Renames the identifier of +tenant+ and its schema in one transaction, keeping every row.
      #
      # @raise [Error::InvalidIdentifier, Error::ReservedIdentifier] +to+ is not a valid schema name
      # @raise [Error::IdentifierTaken] another tenant already uses +to+
      # @raise [Error::AlreadyProvisioned] a schema named like +to+ already exists
      # @raise [Error::TenantActive] +tenant+ is the active tenant
      def rename(tenant, to:)
        Provisioner.rename(tenant, to: to)
      end

      # Drops the schema of +tenant+ with everything in it.
      def drop(tenant)
        Provisioner.drop(tenant)
      end

      # @return [Boolean] whether +tenant+ is active: always, unless +config.active_scope+ says otherwise
      def active?(tenant)
        return true unless configuration.active_scope

        tenant_class.active.exists?(tenant.id)
      end

      # @return [ActiveRecord::Relation] every tenant (active or not), without switching schema
      # @raise [Error::TenantNotFound] no tenant model is known
      def tenants
        tenant_class.all
      end

      # @return [Class] the model that represents a tenant (from +config.tenant_model+ or the model that includes Tenant)
      # @raise [Error::TenantNotFound] no tenant model is known
      def tenant_class
        name = configuration.tenant_model || @registered_tenant_model
        raise Error::TenantNotFound, "no tenant model: set config.tenant_model or include Lucid::Tenancy::Tenant" unless name

        klass = name.to_s.constantize
        klass.include(Tenant) unless klass < Tenant
        klass
      end

      # @api private
      def register_tenant_model(klass)
        configured = configuration.tenant_model
        if configured && configured.to_s != klass.name
          raise Error::ConfigurationConflict, "tenant model is configured as #{configured} but #{klass.name} includes Lucid::Tenancy::Tenant"
        end
        if @registered_tenant_model && @registered_tenant_model != klass.name
          raise Error::ConfigurationConflict, "#{@registered_tenant_model} and #{klass.name} are both declared as tenant model"
        end

        @registered_tenant_model = klass.name
      end

      # @api private
      def register_tenant_identifier(klass, attribute)
        configured = configuration
        return unless configured.tenant_identifier_explicit? && configured.tenant_identifier != attribute

        raise Error::ConfigurationConflict,
              "#{klass.name} identifies tenants by #{attribute} but config.tenant_identifier is #{configured.tenant_identifier}"
      end

      # @api private
      def forget_registered_tenant_model!
        @registered_tenant_model = nil
      end

      # Name of the primary database configuration. Does not need an established connection on
      # +ActiveRecord::Base+, so it also works while Rails re-establishes it (e.g. +db:schema:dump+).
      #
      # @return [String, nil]
      def primary_db_name
        ActiveRecord::Base.connection_pool.db_config.name
      rescue ActiveRecord::ConnectionNotDefined
        ActiveRecord::Base.configurations
                          .configs_for(env_name: ActiveRecord::ConnectionHandling::DEFAULT_ENV.call)
                          .first&.name
      end

      # @api private
      def search_path_for(tenant, connection)
        shared_schema = connection.quote_schema_name(configuration.shared_schema)
        return shared_schema unless tenant

        "#{connection.quote_schema_name(tenant.schema_name)}, #{shared_schema}"
      end

      private

      def resolve(tenant)
        return nil if tenant.nil?
        return tenant if tenant.respond_to?(:schema_name)

        tenant_class.find_by_tenancy_identifier(tenant) ||
          raise(Error::TenantNotFound, "no tenant #{tenant.inspect}")
      end

      def activate(tenant)
        State.tenant = tenant
        connection = ActiveRecord::Base.lease_connection
        connection.lucid_tenancy_apply(search_path_for(tenant, connection))
      end
    end
  end
end

ActiveSupport.on_load(:active_record) do
  include Lucid::Tenancy::Model
  ActiveRecord::Migration.include Lucid::Tenancy::Migration
end

require "lucid/tenancy/railtie" if defined?(Rails::Railtie)

ActiveSupport.on_load(:active_record_postgresqladapter) do
  prepend Lucid::Tenancy::ConnectionExtension
  set_callback :checkin, :before, :lucid_tenancy_reset
  set_callback :checkout, :after, :lucid_tenancy_checkout
end
