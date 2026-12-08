require "migration_helper"
require "rack/mock"
require "lucid/tenancy/railtie"

class ActiveTenantsTest < MigrationTenancyTest
  ADD_NICKNAME = "add_column :students, :nickname, :string".freeze

  def setup
    super
    prepare_template
    connection.execute("ALTER TABLE public.tt_organizations ADD COLUMN active boolean NOT NULL DEFAULT true")
    ActiveRecord::Base.connection_pool.schema_cache.clear!
    @klass.reset_column_information
    Lucid::Tenancy.configuration.base_domain = "app.test"
    Lucid::Tenancy.configuration.trusted_proxies = ["127.0.0.1"]
    @alfa, @beta, @gama = provision_all("alfa", "beta", "gama")
    @beta.update_columns(active: false)
  end

  def teardown
    super
    ActiveRecord::Base.connection_pool.schema_cache.clear!
  end

  def use_active_scope
    Lucid::Tenancy.configuration.active_scope = ->(relation) { relation.where(active: true) }
  end

  def probe
    ->(_env) { [200, { "content-type" => "text/plain" }, [Lucid::Tenancy.current&.schema_name.to_s]] }
  end

  def call_middleware(host)
    app = Lucid::Tenancy::Middleware.new(probe)
    status, _headers, body = app.call(Rack::MockRequest.env_for("http://#{host}/"))
    content = +""
    body.each { |chunk| content << chunk }
    body.close if body.respond_to?(:close)
    [status, content]
  end

  def test_active_scope_defaults_to_nil
    # assert
    assert_nil Lucid::Tenancy.configuration.active_scope
  end

  def test_active_returns_every_tenant_without_an_active_scope
    # act
    active = @klass.active

    # assert
    assert_equal %w[alfa beta gama], active.map(&:subdomain).sort
  end

  def test_active_applies_the_configured_scope
    # arrange
    use_active_scope

    # act
    active = @klass.active

    # assert
    assert_kind_of ActiveRecord::Relation, active
    assert_equal %w[alfa gama], active.map(&:subdomain).sort
  end

  def test_active_predicate_is_true_for_every_tenant_without_a_scope
    # assert
    assert_equal true, Lucid::Tenancy.active?(@alfa)
    assert_equal true, Lucid::Tenancy.active?(@beta)
  end

  def test_active_predicate_follows_the_scope
    # arrange
    use_active_scope

    # act
    results = [@alfa, @beta, @gama].map { |tenant| Lucid::Tenancy.active?(tenant) }

    # assert
    assert_equal [true, false, true], results
  end

  def test_within_each_visits_every_tenant_without_a_scope
    # arrange
    seen = []

    # act
    @klass.within_each { |tenant| seen << tenant.subdomain }

    # assert
    assert_equal %w[alfa beta gama], seen
  end

  def test_within_each_visits_only_active_tenants_by_default
    # arrange
    use_active_scope
    seen = []

    # act
    result = @klass.within_each { |tenant| seen << [tenant.subdomain, current_schema] }

    # assert
    assert_equal [%w[alfa alfa], %w[gama gama]], seen
    assert_equal({}, result)
  end

  def test_within_each_includes_inactive_tenants_on_request
    # arrange
    use_active_scope
    seen = []

    # act
    @klass.within_each(include_inactive: true) { |tenant| seen << tenant.subdomain }

    # assert
    assert_equal %w[alfa beta gama], seen
  end

  def test_within_each_without_block_respects_the_active_scope
    # arrange
    use_active_scope

    # act
    default = @klass.within_each.map(&:subdomain)
    everything = @klass.within_each(include_inactive: true).map(&:subdomain)

    # assert
    assert_equal %w[alfa gama], default
    assert_equal %w[alfa beta gama], everything
  end

  def test_within_each_still_returns_failures_while_skipping_inactive_tenants
    # arrange
    use_active_scope
    seen = []

    # act
    failures = @klass.within_each do |tenant|
      seen << tenant.subdomain
      raise "boom" if tenant.subdomain == "alfa"
    end

    # assert
    assert_equal %w[alfa gama], seen
    assert_equal ["alfa"], failures.keys.map { |tenant| tenant.respond_to?(:subdomain) ? tenant.subdomain : tenant.to_s }
  end

  def test_within_each_bang_visits_only_active_tenants_by_default
    # arrange
    use_active_scope
    seen = []

    # act
    @klass.within_each! { |tenant| seen << tenant.subdomain }

    # assert
    assert_equal %w[alfa gama], seen
  end

  def test_within_each_bang_includes_inactive_tenants_on_request
    # arrange
    use_active_scope
    seen = []

    # act
    @klass.within_each!(include_inactive: true) { |tenant| seen << tenant.subdomain }

    # assert
    assert_equal %w[alfa beta gama], seen
  end

  def test_within_each_bang_without_block_respects_the_kwarg
    # arrange
    use_active_scope

    # act
    default = @klass.within_each!.map(&:subdomain)
    everything = @klass.within_each!(include_inactive: true).map(&:subdomain)

    # assert
    assert_equal %w[alfa gama], default
    assert_equal %w[alfa beta gama], everything
  end

  def test_with_works_for_an_inactive_tenant
    # arrange
    use_active_scope

    # act
    inside = Lucid::Tenancy.with(tenant: @beta) { [current_schema, Lucid::Tenancy.current == @beta] }

    # assert
    assert_equal ["beta", true], inside
    assert_nil Lucid::Tenancy.current
  end

  def test_tenants_covers_inactive_tenants
    # arrange
    use_active_scope

    # act
    tenants = Lucid::Tenancy.tenants

    # assert
    assert_equal %w[alfa beta gama], tenants.map(&:subdomain).sort
  end

  def test_migrate_covers_an_inactive_tenant
    # arrange
    use_active_scope
    write_migration("20260101000001", "add_nickname", mode: :tenant, body: ADD_NICKNAME)

    # act
    migrate

    # assert
    %w[alfa beta gama tt_template].each do |schema|
      assert_includes columns(schema, "students"), "nickname", schema
    end
  end

  def test_pending_covers_an_inactive_tenant
    # arrange
    use_active_scope
    write_migration("20260101000001", "add_nickname", mode: :tenant, body: ADD_NICKNAME)

    # act
    pending = Lucid::Tenancy.pending(paths: [@migrations_dir])

    # assert
    assert_equal [20260101000001], pending["beta"]
  end

  def test_on_inactive_tenant_defaults_to_the_missing_tenant_answer
    # arrange
    use_active_scope

    # act
    inactive = call_middleware("beta.app.test")
    missing = call_middleware("nobody.app.test")

    # assert
    assert_equal [404, "Not Found"], inactive
    assert_equal missing, inactive
  end

  def test_on_inactive_tenant_default_delegates_to_a_custom_on_missing_tenant
    # arrange
    use_active_scope
    Lucid::Tenancy.configuration.on_missing_tenant = ->(_env) { [410, {}, ["gone"]] }

    # act
    status, body = call_middleware("beta.app.test")

    # assert
    assert_equal 410, status
    assert_equal "gone", body
  end

  def test_on_inactive_tenant_handler_receives_env_and_tenant
    # arrange
    use_active_scope
    received = nil
    Lucid::Tenancy.configuration.on_inactive_tenant = lambda do |env, tenant|
      received = [env["HTTP_HOST"] || env["SERVER_NAME"], tenant]
      [503, {}, ["suspended"]]
    end

    # act
    status, body = call_middleware("beta.app.test")

    # assert
    assert_equal 503, status
    assert_equal "suspended", body
    assert_equal @beta, received.last
    assert_nil Lucid::Tenancy.current
    assert_equal "public", current_schema
  end

  def test_middleware_does_not_run_the_app_for_an_inactive_tenant
    # arrange
    use_active_scope
    called = false
    app = Lucid::Tenancy::Middleware.new(->(_env) { called = true; [200, {}, ["ok"]] })

    # act
    app.call(Rack::MockRequest.env_for("http://beta.app.test/"))

    # assert
    refute called
  end

  def test_middleware_serves_active_tenants
    # arrange
    use_active_scope

    # act
    status, body = call_middleware("alfa.app.test")

    # assert
    assert_equal 200, status
    assert_equal "alfa", body
  end

  def test_middleware_serves_every_tenant_without_a_scope
    # act
    status, body = call_middleware("beta.app.test")

    # assert
    assert_equal 200, status
    assert_equal "beta", body
  end

  def test_reset_configuration_clears_the_active_scope_and_inactive_handler
    # arrange
    use_active_scope
    Lucid::Tenancy.configuration.on_inactive_tenant = ->(_env, _tenant) { [503, {}, []] }

    # act
    Lucid::Tenancy.reset_configuration!

    # assert
    assert_nil Lucid::Tenancy.configuration.active_scope
  end
end
