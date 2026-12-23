# frozen_string_literal: true

# Edge cases in how collection and interface types match their members.
class MatchingTest < Quickdraw::Test
	include Literal::Types

	class Methods
		def open = 1
		private def closed = 1
		protected def guarded = 1
	end

	class Ghost
		def respond_to_missing?(name, include_private = false) = :ghost == name || super
	end

	class Claimant
		def respond_to?(name, include_private = false) = :claimed == name
	end

	Odd = Object.new
	def Odd.===(value) = Integer === value && value.odd?

	class Defaulting < Hash
		def [](key) = super || "default"
	end

	test "_Interface asks for public methods, as respond_to? does" do
		assert _Interface(:open) === Methods.new
		refute _Interface(:closed) === Methods.new
		refute _Interface(:guarded) === Methods.new
		refute _Interface(:open, :closed) === Methods.new
		assert _Interface(:ghost) === Ghost.new
		assert _Interface(:claimed) === Claimant.new
		refute _Interface(:to_s) === Claimant.new
		assert_raises(NoMethodError) { _Interface(:open) === BasicObject.new }
	end

	test "collections match each member with ===" do
		assert _Array(Integer) === [1, 2]
		refute _Array(Integer) === [1, "2"]
		assert _Array(Odd) === [1, 3]
		refute _Array(Odd) === [1, 2]
		assert _Array(1..2) === [1, 2]
		assert _Set(String) === Set["a"]
		refute _Set(String) === Set["a", 1]
		assert _Set(Odd) === Set[1]
		assert _Hash(String, Odd) === { "a" => 1 }
		refute _Hash(String, Odd) === { "a" => 2 }
		refute _Hash(String, Integer) === { a: 1 }
		assert _Tuple(String, Odd) === ["a", 1]
		refute _Tuple(String, Odd) === ["a", 1, 2]
		refute _Tuple(String, Odd) === ["a", 2]
	end

	test "_Map reads through a Hash subclass's []" do
		assert _Map(a: String) === Defaulting.new
		refute _Map(a: String) === {}
		assert _Map(a: String) === Hash.new("default")
		assert _Map(a: _Nilable(String)) === {}
	end

	test "an error raised by a member's === comes through" do
		type = _Predicate("boom") { raise "boom" }

		assert_raises(RuntimeError) { _Array(type) === [1] }
		assert_raises(RuntimeError) { _Hash(type, Integer) === { 1 => 1 } }
		assert_raises(RuntimeError) { _Set(type) === Set[1] }
	end

	test "typed collections reject what their types reject" do
		assert_raises(Literal::TypeError) { Literal::Array(Integer).new("1") }
		assert_raises(Literal::TypeError) { Literal::Set(Integer).new("1") }
		assert_raises(Literal::TypeError) { Literal::Hash(String, Integer).new({ "a" => "1" }) }
		assert_equal Literal::Array(Odd).new(1).to_a, [1]
		assert_equal Literal::Hash(String, Odd).new({ "a" => 1 }).to_h, { "a" => 1 }
	end
end
