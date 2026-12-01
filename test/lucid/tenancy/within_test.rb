require "test_helper"
require "logger"

class WithinTest < TenancyTest
  def setup
    super
    use_dump(VALID_DUMP)
    @klass = define_tenant_model
    @zzz = provision_tenant(@klass, "zzz")
    @beta = provision_tenant(@klass, "beta")
    @gama = provision_tenant(@klass, "gama")
    insert_student(@beta, "aluno de beta")
    insert_student(@gama, "aluno de gama")
    insert_student(@gama, "outro de gama")
    @log = StringIO.new
    @original_logger = ActiveRecord::Base.logger
    ActiveRecord::Base.logger = Logger.new(@log)
  end

  def teardown
    ActiveRecord::Base.logger = @original_logger
    super
  end

  def search_path
    connection.select_value("SHOW search_path")
  end

  def student_count
    connection.select_value("SELECT count(*) FROM students")
  end

  def test_within_returns_the_block_value
    # act
    count = @beta.within { student_count }

    # assert
    assert_equal 1, count
  end

  def test_within_sets_current_tenant_inside_block
    # act
    inside = @beta.within { [Lucid::Tenancy.current == @beta, current_schema] }

    # assert
    assert_equal [true, "beta"], inside
  end

  def test_within_restores_previous_search_path
    # arrange
    Lucid::Tenancy.set(tenant: @zzz)
    before = search_path

    # act
    @beta.within { student_count }

    # assert
    assert_equal before, search_path
    assert_equal "zzz", current_schema
    assert_equal @zzz, Lucid::Tenancy.current
  end

  def test_within_restores_previous_search_path_when_block_raises
    # arrange
    Lucid::Tenancy.set(tenant: @zzz)
    before = search_path

    # act
    error = assert_raises(RuntimeError) { @beta.within { raise "boom" } }

    # assert
    assert_equal "boom", error.message
    assert_equal before, search_path
    assert_equal @zzz, Lucid::Tenancy.current
  end

  def test_within_each_visits_tenants_in_primary_key_order_inside_their_schema
    # arrange
    seen = []

    # act
    result = @klass.within_each { |org| seen << [org.subdomain, current_schema, Lucid::Tenancy.current == org] }

    # assert
    assert_equal [["zzz", "zzz", true], ["beta", "beta", true], ["gama", "gama", true]], seen
    assert_equal({}, result)
    assert_equal "public", current_schema
    assert_nil Lucid::Tenancy.current
  end

  def test_within_each_restores_previous_search_path
    # arrange
    Lucid::Tenancy.set(tenant: @gama)
    before = search_path

    # act
    @klass.within_each { |_org| nil }

    # assert
    assert_equal before, search_path
    assert_equal @gama, Lucid::Tenancy.current
  end

  def test_within_each_respects_relation_scope_and_batch_size
    # arrange
    seen = []

    # act
    @klass.where.not(subdomain: "beta").within_each(batch_size: 1) { |org| seen << org.subdomain }

    # assert
    assert_equal %w[zzz gama], seen
  end

  def test_within_each_respects_start_and_finish
    # arrange
    seen = []

    # act
    @klass.within_each(start: @beta.id, finish: @beta.id) { |org| seen << org.subdomain }
    @klass.within_each(start: @beta.id) { |org| seen << org.subdomain }

    # assert
    assert_equal %w[beta beta gama], seen
  end

  def test_within_each_continues_after_a_failure_and_returns_the_failures
    # arrange
    seen = []

    # act
    failures = @klass.within_each do |org|
      seen << org.subdomain
      raise "boom" if org.subdomain == "beta"
    end

    # assert
    assert_equal %w[zzz beta gama], seen
    assert_equal [@beta], failures.keys
    assert_instance_of RuntimeError, failures[@beta]
    assert_equal "boom", failures[@beta].message
    assert_equal "public", current_schema
    assert_nil Lucid::Tenancy.current
  end

  def test_within_each_logs_the_failure_as_error
    # act
    @klass.within_each { |org| raise "boom" if org.subdomain == "beta" }

    # assert
    line = @log.string.lines.find { |entry| entry.include?("boom") }
    refute_nil line
    assert_match(/ERROR/, line)
    assert_includes line, "beta"
    assert_includes line, "RuntimeError"
    assert_includes line, "boom"
  end

  def test_within_each_without_logger_still_returns_failures
    # arrange
    ActiveRecord::Base.logger = nil

    # act
    failures = @klass.within_each { |org| raise "boom" if org.subdomain == "beta" }

    # assert
    assert_equal [@beta], failures.keys
  end

  def test_within_each_does_not_swallow_interrupt
    # arrange
    seen = []

    # act
    assert_raises(Interrupt) do
      @klass.within_each do |org|
        seen << org.subdomain
        raise Interrupt if org.subdomain == "beta"
      end
    end

    # assert
    assert_equal %w[zzz beta], seen
    assert_equal "public", current_schema
    assert_nil Lucid::Tenancy.current
  end

  def test_within_each_bang_stops_at_the_first_error_and_raises_the_original
    # arrange
    seen = []
    original = RuntimeError.new("boom")

    # act
    error = assert_raises(RuntimeError) do
      @klass.within_each! do |org|
        seen << org.subdomain
        raise original if org.subdomain == "beta"
      end
    end

    # assert
    assert_same original, error
    assert_equal %w[zzz beta], seen
    assert_equal "public", current_schema
    assert_nil Lucid::Tenancy.current
  end

  def test_within_each_bang_restores_previous_search_path_on_error
    # arrange
    Lucid::Tenancy.set(tenant: @gama)
    before = search_path

    # act
    assert_raises(RuntimeError) { @klass.within_each! { |_org| raise "boom" } }

    # assert
    assert_equal before, search_path
  end

  def test_within_each_bang_without_error_visits_everyone_and_returns_nil
    # arrange
    seen = []

    # act
    result = @klass.within_each! { |org| seen << [org.subdomain, current_schema] }

    # assert
    assert_nil result
    assert_equal [%w[zzz zzz], %w[beta beta], %w[gama gama]], seen
  end

  def test_within_each_without_block_returns_an_enumerator_scoped_like_the_relation
    # act
    enumerator = @klass.where.not(subdomain: "zzz").within_each
    selected = enumerator.select { student_count == 2 }

    # assert
    assert_kind_of Enumerator, enumerator
    assert_equal [@gama], selected
    assert_equal "public", current_schema
  end

  def test_within_each_enumerator_keeps_scope_when_evaluated_later
    # arrange
    enumerator = @klass.where.not(subdomain: "beta").within_each

    # act
    @klass.create!(subdomain: "late")
    names = enumerator.map(&:subdomain)

    # assert
    assert_equal %w[zzz gama late], names
  end

  def test_within_each_enumerator_runs_the_block_inside_each_tenant
    # act
    schemas = @klass.within_each.map { |_org| current_schema }

    # assert
    assert_equal %w[zzz beta gama], schemas
  end

  def test_within_each_enumerator_skips_the_tenant_that_failed
    # act
    names = @klass.within_each.map do |org|
      raise "boom" if org.subdomain == "beta"

      org.subdomain
    end

    # assert
    assert_equal %w[zzz gama], names
    assert_includes @log.string, "beta"
    assert_includes @log.string, "boom"
  end

  def test_within_each_bang_without_block_maps_counts_in_primary_key_order
    # act
    counts = @klass.within_each!.map { |_org| student_count }

    # assert
    assert_equal [0, 1, 2], counts
  end

  def test_within_each_bang_enumerator_propagates_the_error
    # act
    error = assert_raises(RuntimeError) do
      @klass.within_each!.map { |org| org.subdomain == "beta" ? raise("boom") : org.subdomain }
    end

    # assert
    assert_equal "boom", error.message
    assert_equal "public", current_schema
  end
end
