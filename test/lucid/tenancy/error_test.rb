require "test_helper"

class ErrorTest < Minitest::Test
  Error = Lucid::Tenancy::Error

  %i[IdentifierTaken TenantActive].each do |name|
    define_method("test_#{name}_is_a_subclass_of_the_base_error") do
      # arrange
      klass = Error.const_get(name)

      # act
      subclass = klass < Error

      # assert
      assert subclass
      assert_kind_of Error, klass.new("message")
      assert_kind_of StandardError, klass.new("message")
    end

    define_method("test_#{name}_keeps_its_message") do
      # arrange
      klass = Error.const_get(name)

      # act
      error = assert_raises(klass) { raise klass, "detail" }

      # assert
      assert_equal "detail", error.message
    end
  end
end
