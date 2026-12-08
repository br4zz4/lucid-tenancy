require "rack"

module Lucid
  module Tenancy
    # Rack middleware: resolves the tenant of the request, runs the app in its schema and
    # always goes back to the shared schema, even for streamed bodies.
    #
    # Paths in +config.shared_paths+ run without a tenant. A host that names a tenant
    # that does not exist is answered by +config.on_missing_tenant+, and one that exists but is not
    # active (see +config.active_scope+) by +config.on_inactive_tenant+. A host with no tenant
    # at all runs in the shared schema.
    class Middleware
      def initialize(app)
        @app = app
      end

      def call(env)
        Lucid::Tenancy.set(tenant: nil) if Lucid::Tenancy.current
        config = Lucid::Tenancy.configuration
        return clean(@app.call(env)) if shared_path?(env["PATH_INFO"], config.shared_paths)

        identifier = Resolver.identifier(Rack::Request.new(env))
        return clean(@app.call(env)) if identifier.blank?

        tenant = Lucid::Tenancy.tenant_class.find_by_tenancy_identifier(identifier)
        return config.on_missing_tenant.call(env) unless tenant
        return config.on_inactive_tenant.call(env, tenant) unless Lucid::Tenancy.active?(tenant)

        Lucid::Tenancy.set(tenant: tenant)
        clean(@app.call(env))
      rescue StandardError
        Lucid::Tenancy.set(tenant: nil)
        raise
      end

      private

      def clean(response)
        status, headers, body = response
        [status, headers, Rack::BodyProxy.new(body) { release }]
      end

      def release
        Lucid::Tenancy.set(tenant: nil)
      rescue StandardError => e
        (Rails.logger if defined?(Rails) && Rails.respond_to?(:logger))&.warn("lucid-tenancy: could not release the tenant: #{e.message}")
      end

      def shared_path?(path, prefixes)
        prefixes.any? { |prefix| path == prefix || path.start_with?("#{prefix.chomp('/')}/") }
      end
    end
  end
end
