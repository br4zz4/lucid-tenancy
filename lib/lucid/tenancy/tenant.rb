module Lucid
  module Tenancy
    # Included in the model that represents a tenant (a school, an account...).
    #
    # The model lives in the shared schema, gets a validated schema name and knows how to
    # create and drop its own schema.
    #
    # @example
    #   class Organization < ApplicationRecord
    #     include Lucid::Tenancy::Tenant
    #     tenant_identifier :subdomain
    #   end
    module Tenant
      extend ActiveSupport::Concern

      included do
        Lucid::Tenancy.register_tenant_model(self)
        tenancy :shared
        validate :tenancy_identifier_must_be_valid
        validate :tenancy_identifier_must_not_change, on: :update
      end

      class_methods do
        # Declares (or returns) the attribute that identifies the tenant.
        def tenant_identifier(attribute = nil)
          if attribute
            Lucid::Tenancy.register_tenant_identifier(self, attribute.to_sym)
            @tenant_identifier = attribute.to_sym
          end
          @tenant_identifier || Lucid::Tenancy.configuration.tenant_identifier
        end

        # @return [ActiveRecord::Relation] the tenants of the current scope that are active (see +config.active_scope+);
        #   every tenant when no scope is configured
        def active
          scope = Lucid::Tenancy.configuration.active_scope
          scope ? scope.call(all) : all
        end

        # Runs the block inside each active tenant of the current scope, in primary key order, and keeps going when
        # one fails: the failures are logged and returned.
        #
        # @param batch_size [Integer]
        # @param start [Integer, nil]
        # @param finish [Integer, nil]
        # @param include_inactive [Boolean] also visit the tenants that are not active
        # @yieldparam tenant [Object] the tenant, which is also +Lucid::Tenancy.current+ during the block
        # @return [Hash{Object => StandardError}] the failures by tenant (empty when none failed); without a
        #   block, an +Enumerator+ that skips the tenants that fail
        def within_each(batch_size: 1000, start: nil, finish: nil, include_inactive: false, &block)
          relation = include_inactive ? all : active
          return relation.enum_for(:within_each, batch_size: batch_size, start: start, finish: finish, include_inactive: true) unless block

          failures = {}
          relation.find_each(batch_size: batch_size, start: start, finish: finish) do |tenant|
            Lucid::Tenancy.with(tenant: tenant) { block.call(tenant) }
          rescue StandardError => error
            failures[tenant] = error
            ActiveRecord::Base.logger&.error("lucid-tenancy: tenant #{tenant.tenant_identifier} failed: #{error.class}: #{error.message}")
          end
          failures
        end

        # Same as {within_each}, but stops at the first failure and raises its exception.
        #
        # @param batch_size [Integer]
        # @param start [Integer, nil]
        # @param finish [Integer, nil]
        # @param include_inactive [Boolean] also visit the tenants that are not active
        # @yieldparam tenant [Object] the tenant, which is also +Lucid::Tenancy.current+ during the block
        # @return [nil, Enumerator] +nil+ with a block, an +Enumerator+ without one
        def within_each!(batch_size: 1000, start: nil, finish: nil, include_inactive: false, &block)
          relation = include_inactive ? all : active
          return relation.enum_for(:within_each!, batch_size: batch_size, start: start, finish: finish, include_inactive: true) unless block

          relation.find_each(batch_size: batch_size, start: start, finish: finish) do |tenant|
            Lucid::Tenancy.with(tenant: tenant) { block.call(tenant) }
          end
          nil
        end

        # @api private
        def find_by_tenancy_identifier(identifier)
          find_by(tenant_identifier => identifier.to_s)
        end
      end

      # @return [String] the value of the identifying attribute (the subdomain by default)
      def tenant_identifier
        self[self.class.tenant_identifier]
      end

      # @return [String] the schema of this tenant
      # @raise [Error::InvalidIdentifier, Error::ReservedIdentifier]
      def schema_name
        Identifier.schema_for(self[self.class.tenant_identifier])
      end

      # Runs the block in the schema of this tenant and restores the previous one afterwards.
      #
      # @return the value of the block
      def within(&block)
        Lucid::Tenancy.with(tenant: self, &block)
      end

      # Creates the schema of this tenant from the template dump.
      def provision
        Lucid::Tenancy.provision(self)
      end

      # Renames the identifier of this tenant and its schema, keeping every row.
      def rename(to:)
        Lucid::Tenancy.rename(self, to: to)
      end

      # Drops the schema of this tenant and everything in it.
      def drop
        Lucid::Tenancy.drop(self)
      end

      private

      def tenancy_identifier_must_be_valid
        Identifier.schema_for(self[self.class.tenant_identifier])
      rescue Error::InvalidIdentifier, Error::ReservedIdentifier => error
        errors.add(self.class.tenant_identifier, error.message)
      end

      def tenancy_identifier_must_not_change
        attribute = self.class.tenant_identifier
        errors.add(attribute, "cannot be changed after creation") if will_save_change_to_attribute?(attribute)
      end
    end
  end
end
