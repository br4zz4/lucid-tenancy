require "ipaddr"

module Lucid
  module Tenancy
    # Finds the tenant identifier of a request.
    module Resolver
      module_function

      # @return [String, nil] the identifier, or +nil+ when the request names no tenant
      def identifier(request)
        config = Lucid::Tenancy.configuration
        return nil if outside_base_domain?(host(request))

        found = config.resolver ? config.resolver.call(request) : subdomain(host(request))
        ignored?(found) ? nil : found
      end

      # @api private
      def outside_base_domain?(host)
        config = Lucid::Tenancy.configuration
        return false unless config.strict_base_domain && config.base_domain.present?

        name = host.to_s.split(":").first.to_s.downcase
        return false if flat_identifier(name, config.tenant_host_suffix)

        base = config.base_domain.downcase
        name != base && !name.end_with?(".#{base}")
      end

      # @api private
      def ignored?(identifier)
        return false if identifier.blank?

        Lucid::Tenancy.configuration.ignored_identifiers.map { |ignored| ignored.to_s.downcase }.include?(identifier.to_s.downcase)
      end

      # @return [String, nil] the part of +host+ before +config.tenant_host_suffix+ when it is set (the identifier has no dot),
      #   otherwise before +config.base_domain+
      def subdomain(host)
        config = Lucid::Tenancy.configuration
        return nil if host.blank?
        return flat_identifier(host.split(":").first.downcase, config.tenant_host_suffix) if config.tenant_host_suffix.present?

        base = config.base_domain
        return nil if base.blank?

        host = host.split(":").first.downcase
        return nil unless host.end_with?(".#{base.downcase}")

        host.delete_suffix(".#{base.downcase}").presence
      end

      # @api private
      def flat_identifier(name, suffix)
        return nil if suffix.blank? || !name.end_with?(suffix.downcase)

        identifier = name.delete_suffix(suffix.downcase)
        identifier.presence unless identifier.include?(".")
      end

      # The host of the request. X-Forwarded-Host is used only when the request comes from a trusted proxy.
      def host(request)
        forwarded = request.get_header("HTTP_X_FORWARDED_HOST")
        return own_host(request) if forwarded.blank? || !trusted?(request.get_header("REMOTE_ADDR"))

        forwarded.split(",").first.strip
      end

      # The host the client connected to, never X-Forwarded-Host (Rack would use it for any caller).
      def own_host(request)
        request.get_header("HTTP_HOST").presence || request.get_header("SERVER_NAME").to_s
      end

      def trusted?(address)
        return false if address.blank?

        Lucid::Tenancy.configuration.trusted_proxies.any? do |proxy|
          IPAddr.new(proxy.to_s).include?(IPAddr.new(address))
        rescue IPAddr::InvalidAddressError
          false
        end
      end
    end
  end
end
