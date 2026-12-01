require "test_helper"

class TenantsTest < TenancyTest
  def search_path
    connection.select_value("SHOW search_path")
  end

  def setup_tenants
    use_dump(VALID_DUMP)
    @klass = define_tenant_model
    @tenants = %w[alfa beta gama].map { |name| provision_tenant(@klass, name) }
  end

  def test_tenants_returns_a_relation_of_the_tenant_model
    # arrange
    setup_tenants

    # act
    tenants = Lucid::Tenancy.tenants

    # assert
    assert_kind_of ActiveRecord::Relation, tenants
    assert_equal @klass, tenants.klass
    assert_equal %w[alfa beta gama], tenants.map(&:subdomain).sort
  end

  def test_tenants_has_no_order_applied
    # arrange
    setup_tenants

    # act
    tenants = Lucid::Tenancy.tenants

    # assert
    assert_empty tenants.order_values
    refute_match(/ORDER BY/i, tenants.to_sql)
  end

  def test_tenants_is_chainable_and_does_not_switch_schema
    # arrange
    setup_tenants
    statements = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      statements << payload[:sql] if payload[:sql].match?(/search_path/i)
    end
    Lucid::Tenancy.set(tenant: @tenants.first)

    # act
    records = Lucid::Tenancy.tenants.where.not(subdomain: "beta").to_a
    schema_after = current_schema
    path_after = search_path
    ActiveSupport::Notifications.unsubscribe(subscriber)

    # assert
    assert_equal %w[alfa gama], records.map(&:subdomain).sort
    assert(records.all? { |record| record.is_a?(@klass) })
    assert_equal "alfa", schema_after
    assert_includes path_after, "alfa"
    assert_empty(statements.grep(/"?(beta|gama)"?/))
  end

  def test_tenants_without_tenant_model_raises_not_found
    # act & assert
    assert_raises(Lucid::Tenancy::Error::TenantNotFound) { Lucid::Tenancy.tenants }
  end

  def test_relation_each_does_not_switch_schema
    # arrange
    setup_tenants
    schemas = []

    # act
    Lucid::Tenancy.tenants.each { |_tenant| schemas << current_schema }

    # assert
    assert_equal %w[public public public], schemas
    assert_equal "public", current_schema
  end

  def test_relation_each_does_not_set_current_tenant
    # arrange
    setup_tenants
    currents = []

    # act
    Lucid::Tenancy.tenants.each { |_tenant| currents << Lucid::Tenancy.current }

    # assert
    assert_equal [nil, nil, nil], currents
  end
end
