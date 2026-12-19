require "test_helper"

class HostsSuffixTest < TenancyTest
  Hosts = Lucid::Tenancy::Hosts
  Resolver = Lucid::Tenancy::Resolver
  SUFFIX = "-staging.lunetamagica.com.br".freeze
  FakeIdentified = Struct.new(:tenant_identifier)

  def setup
    super
    Lucid::Tenancy.configure do |config|
      config.base_domain = "staging.lunetamagica.com.br"
      config.tenant_host_suffix = SUFFIX
    end
  end

  def request_for(host)
    Rack::Request.new(Rack::MockRequest.env_for("http://#{host}/"))
  end

  def test_default_is_nil
    # arrange
    Lucid::Tenancy.reset_configuration!

    # act
    suffix = Lucid::Tenancy.configuration.tenant_host_suffix

    # assert
    assert_nil suffix
  end

  def test_subdomain_extracts_the_identifier_of_a_flat_host
    # act
    identifier = Resolver.subdomain("escola-staging.lunetamagica.com.br")

    # assert
    assert_equal "escola", identifier
  end

  def test_subdomain_ignores_the_port_and_the_case
    # act
    identifier = Resolver.subdomain("Escola-Staging.LunetaMagica.com.br:3000")

    # assert
    assert_equal "escola", identifier
  end

  def test_subdomain_is_nil_for_hosts_without_the_suffix
    # act
    hosts = ["escola.lunetamagica.com.br", "escola.staging.lunetamagica.com.br", "staging.lunetamagica.com.br"]

    # assert
    hosts.each { |host| assert_nil Resolver.subdomain(host), host }
  end

  def test_subdomain_is_nil_when_the_identifier_has_a_dot
    # act
    identifier = Resolver.subdomain("a.b-staging.lunetamagica.com.br")

    # assert
    assert_nil identifier
  end

  def test_subdomain_is_nil_when_the_identifier_is_empty
    # act
    identifier = Resolver.subdomain("-staging.lunetamagica.com.br")

    # assert
    assert_nil identifier
  end

  def test_identifier_resolves_a_flat_host_and_ignores_a_host_without_the_suffix
    # act
    flat = Resolver.identifier(request_for("escola-staging.lunetamagica.com.br"))
    plain = Resolver.identifier(request_for("escola.lunetamagica.com.br"))

    # assert
    assert_equal "escola", flat
    assert_nil plain
  end

  def test_outside_base_domain_accepts_flat_hosts_when_strict
    # arrange
    Lucid::Tenancy.configure { |config| config.strict_base_domain = true }

    # act
    flat = Resolver.outside_base_domain?("escola-staging.lunetamagica.com.br")
    base = Resolver.outside_base_domain?("alfa.staging.lunetamagica.com.br")
    foreign = Resolver.outside_base_domain?("evil.test")

    # assert
    assert_equal false, flat
    assert_equal false, base
    assert_equal true, foreign
  end

  def test_identifier_resolves_a_flat_host_when_strict
    # arrange
    Lucid::Tenancy.configure { |config| config.strict_base_domain = true }

    # act
    identifier = Resolver.identifier(request_for("escola-staging.lunetamagica.com.br"))

    # assert
    assert_equal "escola", identifier
  end

  def test_allowed_has_the_base_domain_and_the_flat_host_regexp
    # act
    allowed = Hosts.allowed

    # assert
    assert_equal [".staging.lunetamagica.com.br", /\A[a-z0-9-]+-staging\.lunetamagica\.com\.br\z/], allowed
  end

  def test_allowed_regexp_matches_only_flat_hosts
    # arrange
    regexp = Hosts.allowed.last

    # act
    matches = ["escola-staging.lunetamagica.com.br", "a-b-staging.lunetamagica.com.br"].map { |host| regexp.match?(host) }
    misses = ["x.y-staging.lunetamagica.com.br", "escola-staging.lunetamagica.com.br.evil.test", "escolaXstaging.lunetamagica.com.br"]
             .map { |host| regexp.match?(host) }

    # assert
    assert_equal [true, true], matches
    assert_equal [false, false, false], misses
  end

  def test_allowed_with_only_the_suffix_has_just_the_regexp
    # arrange
    Lucid::Tenancy.configure { |config| config.base_domain = nil }

    # act
    allowed = Hosts.allowed

    # assert
    assert_equal [/\A[a-z0-9-]+-staging\.lunetamagica\.com\.br\z/], allowed
  end

  def test_host_for_appends_the_suffix
    # act
    host = Hosts.host_for("escola")

    # assert
    assert_equal "escola-staging.lunetamagica.com.br", host
  end

  def test_host_for_without_suffix_uses_the_base_domain
    # arrange
    Lucid::Tenancy.configure do |config|
      config.tenant_host_suffix = nil
      config.base_domain = "app.test"
    end

    # act
    host = Hosts.host_for("alfa")

    # assert
    assert_equal "alfa.app.test", host
  end

  def test_host_for_without_suffix_and_base_domain_raises
    # arrange
    Lucid::Tenancy.configure do |config|
      config.tenant_host_suffix = nil
      config.base_domain = nil
    end

    # act & assert
    assert_raises(Lucid::Tenancy::Error::ConfigurationConflict) { Hosts.host_for("alfa") }
  end

  def test_url_options_uses_the_flat_host
    # act
    options = Hosts.url_options_for(FakeIdentified.new("escola"))

    # assert
    assert_equal({ host: "escola-staging.lunetamagica.com.br" }, options)
  end

  def test_url_options_keeps_a_non_standard_port
    # act
    options = Hosts.url_options_for(FakeIdentified.new("escola"), port: 3000)

    # assert
    assert_equal({ host: "escola-staging.lunetamagica.com.br", port: 3000 }, options)
  end
end
