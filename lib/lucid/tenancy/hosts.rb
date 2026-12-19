module Lucid
  module Tenancy
    # Helpers to build the hosts of the tenants from +config.base_domain+, never from the request.
    module Hosts
      STANDARD_PORTS = [80, 443].freeze

      module_function

      # Value for +config.hosts+: the base domain and all its subdomains.
      #
      # @example
      #   config.hosts = Lucid::Tenancy::Hosts.allowed
      #
      # With +config.tenant_host_suffix+ set, it also allows the flat tenant hosts.
      #
      # @return [Array<String, Regexp>] +[".example.com"]+, plus +/\A[a-z0-9-]+-staging\.example\.com\z/+ with a suffix
      # @raise [Lucid::Tenancy::Error::ConfigurationConflict] neither +base_domain+ nor +tenant_host_suffix+ is set
      def allowed
        suffix = tenant_host_suffix
        return [".#{base_domain!}"] unless suffix

        base = Lucid::Tenancy.configuration.base_domain
        [*(".#{base}" if base.present?), /\A[a-z0-9-]+#{Regexp.escape(suffix).gsub("\\-", "-")}\z/]
      end

      # Host of a tenant: +"<identifier><tenant_host_suffix>"+, or +"<identifier>.<base_domain>"+ without a suffix.
      #
      # @param identifier [String] the tenant identifier
      # @return [String] +"alfa.example.com"+
      # @raise [Lucid::Tenancy::Error::ConfigurationConflict] +base_domain+ is not set and there is no suffix
      def host_for(identifier)
        suffix = tenant_host_suffix
        suffix ? "#{identifier}#{suffix}" : "#{identifier}.#{base_domain!}"
      end

      # Value for +default_url_options+ of a tenant, built from the configured base domain only.
      #
      # @param tenant [#tenant_identifier] the tenant
      # @param port [Integer, String, nil] omitted from the result when blank, 80 or 443
      # @return [Hash] +{ host: "alfa.example.com" }+, plus +:port+ when it is not standard
      # @raise [Lucid::Tenancy::Error::ConfigurationConflict] +base_domain+ is not set
      def url_options_for(tenant, port: nil)
        options = { host: host_for(tenant.tenant_identifier) }
        number = port.presence&.to_i
        options[:port] = number if number && !STANDARD_PORTS.include?(number)
        options
      end

      # @api private
      def tenant_host_suffix
        Lucid::Tenancy.configuration.tenant_host_suffix.presence&.downcase
      end

      # @api private
      def base_domain!
        base = Lucid::Tenancy.configuration.base_domain
        return base if base.present?

        raise Error::ConfigurationConflict, "config.base_domain is not set"
      end
    end
  end
end
