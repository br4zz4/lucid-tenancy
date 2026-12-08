require "test_helper"

class SchemaTest < TenancyTest
  def schema_exists?(schema)
    connection.select_value("SELECT 1 FROM information_schema.schemata WHERE schema_name = '#{schema}'").present?
  end

  def test_rename_changes_the_schema_in_the_catalog
    # arrange
    @test_schemas.push("st_alfa", "st_beta")
    connection.execute(%(CREATE SCHEMA "st_alfa"))
    connection.execute(%(CREATE TABLE "st_alfa".students (id serial PRIMARY KEY, name text)))
    connection.execute(%(INSERT INTO "st_alfa".students (name) VALUES ('Ana')))

    # act
    Lucid::Tenancy::Schema.rename("st_alfa", "st_beta")

    # assert
    refute schema_exists?("st_alfa")
    assert schema_exists?("st_beta")
    assert_equal ["Ana"], connection.select_values(%(SELECT name FROM "st_beta".students))
  end

  def test_rename_quotes_schema_names
    # arrange
    @test_schemas.push("st_hy-phen", "st_other-name")
    connection.execute(%(CREATE SCHEMA "st_hy-phen"))

    # act
    Lucid::Tenancy::Schema.rename("st_hy-phen", "st_other-name")

    # assert
    refute schema_exists?("st_hy-phen")
    assert schema_exists?("st_other-name")
  end

  def test_rename_of_missing_schema_raises_database_error
    # arrange
    missing = "st_missing"

    # act & assert
    assert_raises(ActiveRecord::StatementInvalid) { Lucid::Tenancy::Schema.rename(missing, "st_target") }
  end
end
