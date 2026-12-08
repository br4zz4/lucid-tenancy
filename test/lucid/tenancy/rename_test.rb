require "test_helper"

class RenameTest < TenancyTest
  Error = Lucid::Tenancy::Error

  def setup
    super
    use_dump(VALID_DUMP)
    @klass = define_tenant_model
  end

  def build_provisioned(subdomain)
    @test_schemas << subdomain
    tenant = @klass.create!(subdomain: subdomain)
    tenant.provision
    tenant
  end

  def schema_exists?(schema)
    connection.select_value("SELECT 1 FROM information_schema.schemata WHERE schema_name = '#{schema}'").present?
  end

  def student_names(schema)
    connection.select_values(%(SELECT name FROM "#{schema}".students ORDER BY name))
  end

  def seed_students(schema)
    %w[Ana Bia Caio].each { |name| connection.execute(%(INSERT INTO "#{schema}".students (name) VALUES ('#{name}'))) }
  end

  def captured_alter_statements
    statements = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      statements << payload[:sql] if payload[:sql] =~ /ALTER SCHEMA/i
    end
    yield
    statements
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  def test_rename_changes_identifier_and_schema_preserving_data
    # arrange
    alfa = build_provisioned("alfa")
    seed_students("alfa")
    @test_schemas << "beta"

    # act
    returned = Lucid::Tenancy.rename(alfa, to: "beta")
    seen = Lucid::Tenancy.with(tenant: "beta") { connection.select_values("SELECT name FROM students ORDER BY name") }

    # assert
    assert_same alfa, returned
    assert_equal "beta", alfa.subdomain
    assert_equal "beta", @klass.find(alfa.id).subdomain
    assert schema_exists?("beta")
    refute schema_exists?("alfa")
    assert_equal %w[Ana Bia Caio], student_names("beta")
    assert_equal %w[Ana Bia Caio], seen
  end

  def test_rename_with_hyphen_creates_schema_with_underscore
    # arrange
    alfa = build_provisioned("alfa")
    @test_schemas << "escola_magica"

    # act
    alfa.rename(to: "escola-magica")

    # assert
    assert schema_exists?("escola_magica")
    refute schema_exists?("alfa")
    assert_equal "escola-magica", @klass.find(alfa.id).subdomain
    assert_equal "escola_magica", alfa.schema_name
  end

  def test_rename_to_invalid_identifier_raises_and_changes_nothing
    # arrange
    alfa = build_provisioned("alfa")
    seed_students("alfa")

    # act
    error = assert_raises(Error::InvalidIdentifier) { Lucid::Tenancy.rename(alfa, to: "1x") }

    # assert
    assert_kind_of Error::InvalidIdentifier, error
    assert schema_exists?("alfa")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
    assert_equal %w[Ana Bia Caio], student_names("alfa")
  end

  def test_rename_to_public_raises_reserved_and_changes_nothing
    # arrange
    alfa = build_provisioned("alfa")

    # act
    assert_raises(Error::ReservedIdentifier) { Lucid::Tenancy.rename(alfa, to: "public") }

    # assert
    assert schema_exists?("alfa")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_to_configured_reserved_identifier_raises_and_changes_nothing
    # arrange
    Lucid::Tenancy.configure { |config| config.reserved_identifiers = ["admin"] }
    alfa = build_provisioned("alfa")

    # act
    assert_raises(Error::ReservedIdentifier) { Lucid::Tenancy.rename(alfa, to: "admin") }

    # assert
    assert schema_exists?("alfa")
    refute schema_exists?("admin")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_to_identifier_of_another_tenant_raises_identifier_taken
    # arrange
    alfa = build_provisioned("alfa")
    build_provisioned("beta")

    # act
    assert_raises(Error::IdentifierTaken) { Lucid::Tenancy.rename(alfa, to: "beta") }

    # assert
    assert schema_exists?("alfa")
    assert schema_exists?("beta")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_to_existing_schema_without_tenant_raises_already_provisioned
    # arrange
    alfa = build_provisioned("alfa")
    @test_schemas << "gama"
    connection.execute(%(CREATE SCHEMA "gama"))

    # act
    assert_raises(Error::AlreadyProvisioned) { Lucid::Tenancy.rename(alfa, to: "gama") }

    # assert
    assert schema_exists?("alfa")
    assert schema_exists?("gama")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_from_inside_the_active_tenant_raises_tenant_active
    # arrange
    alfa = build_provisioned("alfa")

    # act
    Lucid::Tenancy.with(tenant: alfa) do
      assert_raises(Error::TenantActive) { Lucid::Tenancy.rename(alfa, to: "beta") }
    end

    # assert
    assert schema_exists?("alfa")
    refute schema_exists?("beta")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_failure_updating_identifier_rolls_back_schema_rename
    # arrange
    alfa = build_provisioned("alfa")
    seed_students("alfa")
    @test_schemas << "beta"
    connection.execute(<<~SQL)
      CREATE FUNCTION tt_reject_beta() RETURNS trigger AS $$
      BEGIN
        IF NEW.subdomain = 'beta' THEN RAISE EXCEPTION 'rejected'; END IF;
        RETURN NEW;
      END $$ LANGUAGE plpgsql
    SQL
    connection.execute("CREATE TRIGGER tt_reject_beta BEFORE UPDATE ON tt_organizations FOR EACH ROW EXECUTE FUNCTION tt_reject_beta()")

    # act
    assert_raises(ActiveRecord::StatementInvalid) { Lucid::Tenancy.rename(alfa, to: "beta") }

    # assert
    assert schema_exists?("alfa")
    refute schema_exists?("beta")
    assert_equal %w[Ana Bia Caio], student_names("alfa")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
    assert_equal "alfa", alfa.subdomain
    assert_equal "alfa", alfa.schema_name
  ensure
    connection.execute("DROP FUNCTION IF EXISTS tt_reject_beta() CASCADE")
  end

  def test_rename_to_identifier_deriving_the_schema_of_another_tenant_raises_identifier_taken
    # arrange
    alfa = build_provisioned("alfa")
    build_provisioned("escola_magica")

    # act
    assert_raises(Error::IdentifierTaken) { Lucid::Tenancy.rename(alfa, to: "escola-magica") }

    # assert
    assert schema_exists?("alfa")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_to_identifier_deriving_the_schema_of_an_unprovisioned_tenant_raises_identifier_taken
    # arrange
    alfa = build_provisioned("alfa")
    @klass.create!(subdomain: "escola_magica")

    # act
    assert_raises(Error::IdentifierTaken) { Lucid::Tenancy.rename(alfa, to: "escola-magica") }

    # assert
    assert schema_exists?("alfa")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_to_identifier_differing_only_by_case_raises_identifier_taken
    # arrange
    beta = build_provisioned("beta")
    build_provisioned("alfa")

    # act
    assert_raises(Error::IdentifierTaken) { Lucid::Tenancy.rename(beta, to: "Alfa") }

    # assert
    assert schema_exists?("beta")
    assert_equal "beta", @klass.find(beta.id).subdomain
  end

  def test_rename_to_identifier_deriving_the_same_schema_only_updates_the_column
    # arrange
    tenant = build_provisioned("escola-magica")
    @test_schemas << "escola_magica"
    seed_students("escola_magica")

    # act
    statements = captured_alter_statements { Lucid::Tenancy.rename(tenant, to: "escola_magica") }

    # assert
    assert_empty statements
    assert_equal "escola_magica", tenant.subdomain
    assert_equal "escola_magica", @klass.find(tenant.id).subdomain
    assert_equal "escola_magica", tenant.schema_name
    assert schema_exists?("escola_magica")
    assert_equal %w[Ana Bia Caio], student_names("escola_magica")
  end

  def test_rename_of_unprovisioned_tenant_raises_not_provisioned
    # arrange
    alfa = @klass.create!(subdomain: "alfa")
    @test_schemas << "beta"

    # act
    assert_raises(Error::NotProvisioned) { Lucid::Tenancy.rename(alfa, to: "beta") }

    # assert
    refute schema_exists?("alfa")
    refute schema_exists?("beta")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_of_tenant_deleted_by_another_process_raises_tenant_not_found
    # arrange
    alfa = build_provisioned("alfa")
    seed_students("alfa")
    @test_schemas << "beta"
    @klass.where(id: alfa.id).delete_all

    # act
    assert_raises(Error::TenantNotFound) { Lucid::Tenancy.rename(alfa, to: "beta") }

    # assert
    assert schema_exists?("alfa")
    refute schema_exists?("beta")
    assert_equal %w[Ana Bia Caio], student_names("alfa")
    assert_equal "alfa", alfa.subdomain
  end

  def test_rename_raises_tenant_active_when_current_is_another_instance_of_the_same_record
    # arrange
    alfa = build_provisioned("alfa")
    other_instance = @klass.find(alfa.id)

    # act
    Lucid::Tenancy.with(tenant: other_instance) do
      assert_raises(Error::TenantActive) { Lucid::Tenancy.rename(alfa, to: "beta") }
    end

    # assert
    assert schema_exists?("alfa")
    refute schema_exists?("beta")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_raises_tenant_active_when_current_is_another_record_with_the_same_schema
    # arrange
    alfa = build_provisioned("alfa")
    twin = @klass.create!(subdomain: "Alfa")

    # act
    Lucid::Tenancy.with(tenant: twin) do
      assert_raises(Error::TenantActive) { Lucid::Tenancy.rename(alfa, to: "beta") }
    end

    # assert
    assert schema_exists?("alfa")
    refute schema_exists?("beta")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_rename_to_same_identifier_runs_no_alter_and_returns_tenant
    # arrange
    alfa = build_provisioned("alfa")

    # act
    returned = nil
    statements = captured_alter_statements { returned = Lucid::Tenancy.rename(alfa, to: "alfa") }

    # assert
    assert_empty statements
    assert_same alfa, returned
    assert schema_exists?("alfa")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end

  def test_plain_update_of_identifier_stays_blocked
    # arrange
    alfa = build_provisioned("alfa")

    # act
    result = alfa.update(subdomain: "beta")

    # assert
    refute result
    assert_includes alfa.errors[:subdomain].join, "cannot be changed after creation"
    assert schema_exists?("alfa")
    assert_equal "alfa", @klass.find(alfa.id).subdomain
  end
end
