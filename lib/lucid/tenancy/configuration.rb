module Lucid
  module Tenancy
    # Settings, normally written in +config/initializers/lucid_tenancy.rb+.
    #
    # @example
    #   Lucid::Tenancy.configure do |config|
    #     config.tenant_model = "Organization"
    #     config.tenant_identifier = :subdomain
    #   end
    class Configuration
      # @return [String, nil] name of the model that represents a tenant
      attr_accessor :tenant_model
      # @return [Symbol] attribute of the tenant model that identifies it
      attr_reader :tenant_identifier
      # @return [String] schema the tenants are built from (internal, not part of the public API)
      attr_accessor :template_schema
      # @return [String] schema holding the tables shared by every tenant
      attr_accessor :shared_schema
      # @return [Proc, nil] called with the tenant, inside its schema, after it is provisioned
      attr_accessor :after_provision
      # @return [String] path of the template dump loaded to create a tenant schema
      attr_writer :tenant_schema_path
      # @return [String, nil] domain the tenants live under (tenants are its subdomains)
      attr_accessor :base_domain
      # @return [String, nil] suffix of the flat tenant hosts, +"<identifier><suffix>"+ (e.g. +"-staging.example.com"+);
      #   +nil+ keeps the tenants as subdomains of +base_domain+
      attr_accessor :tenant_host_suffix
      # @return [#call, nil] request -> tenant identifier; default: the subdomain under +base_domain+
      attr_accessor :resolver
      # @return [Array<String>] path prefixes served without a tenant (matched on a path boundary)
      attr_accessor :shared_paths
      # @return [#call] Rack app answering when the host names a tenant that does not exist
      attr_accessor :on_missing_tenant
      # @return [#call, nil] relation -> relation of the active tenants; +nil+ makes every tenant active
      attr_accessor :active_scope
      # @return [#call] (env, tenant) -> Rack response, answering when the host names a tenant that exists but is not active;
      #   by default it answers as +on_missing_tenant+
      attr_writer :on_inactive_tenant
      # @return [Array<String, IPAddr>] proxies whose X-Forwarded-Host is trusted
      attr_accessor :trusted_proxies
      # @return [Array<String, Regexp>] identifiers that can never be a tenant, besides the built-in ones
      attr_accessor :reserved_identifiers

      # @return [Array<String>] identifiers the resolver treats as "no tenant" (e.g. +["www"]+)
      attr_accessor :ignored_identifiers
      # @return [Boolean] skip the pooled-connection guard (only when the pool keeps session state)
      attr_accessor :allow_pooled_connection
      # @return [Boolean] when true and +base_domain+ is set, a host outside the base domain resolves to no tenant
      attr_accessor :strict_base_domain

      def tenant_identifier=(attribute)
        @tenant_identifier_explicit = true
        @tenant_identifier = attribute.to_sym
      end

      # @api private
      def tenant_identifier_explicit?
        @tenant_identifier_explicit
      end

      def on_inactive_tenant
        @on_inactive_tenant || ->(env, _tenant) { on_missing_tenant.call(env) }
      end

      def tenant_schema_path
        @tenant_schema_path || (defined?(Rails) && Rails.respond_to?(:root) && Rails.root ? Rails.root.join("db/tenant_schema.rb").to_s : "db/tenant_schema.rb")
      end

      def initialize
        @tenant_model = nil
        @tenant_identifier = :subdomain
        @template_schema = "tenancy_template"
        @shared_schema = "public"
        @reserved_identifiers = []
        @ignored_identifiers = []
        @strict_base_domain = false
        @allow_pooled_connection = false
        @base_domain = nil
        @tenant_host_suffix = nil
        @resolver = nil
        @shared_paths = []
        @on_missing_tenant = ->(_env) { [404, { "content-type" => "text/plain" }, ["Not Found"]] }
        @trusted_proxies = []
        @after_provision = nil
        @active_scope = nil
        @on_inactive_tenant = nil
        @tenant_schema_path = nil
        @tenant_identifier_explicit = false
      end
    end
  end
end
