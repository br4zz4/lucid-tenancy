require "test_helper"

class FacadeTest < Minitest::Test
  %i[each map find select first count size to_a].each do |name|
    define_method("test_lucid_tenancy_does_not_respond_to_#{name}") do
      # arrange
      facade = Lucid::Tenancy

      # act
      responds = facade.respond_to?(name)

      # assert
      refute responds
      assert_raises(NoMethodError) { facade.public_send(name) }
    end
  end

  def test_lucid_tenancy_does_not_include_enumerable
    # arrange
    facade = Lucid::Tenancy

    # act
    included = facade.singleton_class.include?(Enumerable)

    # assert
    refute included
  end

  def test_collection_constant_is_not_defined
    # arrange
    facade = Lucid::Tenancy

    # act
    defined = facade.const_defined?(:Collection, false)

    # assert
    refute defined
  end
end
