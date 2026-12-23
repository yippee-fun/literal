#!/usr/bin/env ruby
# frozen_string_literal: true

# NOTE: This is not a quickdraw test becuase it needs to be run in a single thread.

require "literal"

include Literal::Types

def count_allocations
	x = GC.stat(:total_allocated_objects)
	yield
	GC.stat(:total_allocated_objects) - x
end

def count_warm_allocations(&)
	count_allocations(&)
	count_allocations(&)
	count_allocations(&)
end

def assert_allocations(type, thing)
	count_warm_allocations do
		type === thing
	end.tap do |n|
		puts "#{n} allocations for #{type.inspect} === #{thing.inspect}"
	end
end

assert_allocations(_Any, "anything") => 0
assert_allocations(_Any, false) => 0

assert_allocations(_Array(String), []) => 0
assert_allocations(_Array(String), ["a", "b"]) => 0
assert_allocations(_Array(String), ["a", "b", 1]) => 0

assert_allocations(_Boolean, true) => 0
assert_allocations(_Boolean, false) => 0
assert_allocations(_Boolean, nil) => 0
assert_allocations(_Boolean, 1) => 0

assert_allocations(_Callable, -> {}) => 0
assert_allocations(_Callable, method(:puts)) => 0

assert_allocations(_Class(Enumerable), Array) => 0

assert_allocations(_Descendant(Enumerable), Array) => 0

assert_allocations(_Enumerable(String), []) => 0

assert_allocations(_Float(18.0..), 1.234) => 0

assert_allocations(_Frozen(String), "hello") => 0

assert_allocations(_Hash(String, Integer), { "a" => 1, "b" => 2 }) => 0

assert_allocations(_Integer(18..), 18) => 0

assert_allocations(_Interface(:to_s), "Hello") => 0

assert_allocations(_Intersection(Enumerable, Array), []) => 0

assert_allocations(_JSONData, { "a" => 1, "b" => [true, false, 0, 1.23, nil, { "a" => 1 }] }) => 0

assert_allocations(_Lambda, proc {}) => 0

assert_allocations(_Map(name: String, age: Integer), { name: "Joel", age: 30 }) => 0

assert_allocations(_Never, false) => 0

assert_allocations(_Nilable(String), nil) => 0

assert_allocations(_Not(Integer), 18) => 0

assert_allocations(_Procable, proc {}) => 0

assert_allocations(_Range(Integer), 0..10) => 0

assert_allocations(_Set(String), Set["a", "b", "c"]) => 0

assert_allocations(_String(length: 5..10), "Hello") => 0

assert_allocations(_Symbol(size: 5..10), :symbol) => 0

assert_allocations(_Truthy, true) => 0
assert_allocations(_Truthy, false) => 0

assert_allocations(_Tuple(String, Integer), ["a", 1]) => 0

assert_allocations(_TaggedUnion(string: String, integer: Integer), 1) => 0
assert_allocations(_TaggedUnion(string: String, integer: Integer), :symbol) => 0
assert_allocations(_TaggedUnion(one: 1, string: String), 1.0) => 0
assert_allocations(_TaggedUnion(one: 1, string: String), :symbol) => 0

assert_allocations(_Union(String, "Hello", "World"), "World") => 0
assert_allocations(_Union(String, Integer, nil), 1) => 0
assert_allocations(_Union(String, Integer, nil), :symbol) => 0
assert_allocations(_Union(1, "a", nil), 1.0) => 0
assert_allocations(_Union(1, "a", nil), :symbol) => 0

def assert_resolve_allocations(type, thing)
	count_warm_allocations do
		type.resolve(thing)
	end.tap do |n|
		puts "#{n} allocations for #{type.inspect}.resolve(#{thing.inspect})"
	end
end

assert_resolve_allocations(_Union(String, Integer, nil), 1) => 0
assert_resolve_allocations(_Union(String, Integer, nil), nil) => 0
assert_resolve_allocations(_Union(1, "a", String), 1.0) => 0
assert_resolve_allocations(_TaggedUnion(string: String, integer: Integer), 1) => 0

recursive_union = _Union(nil, _Array(_Deferred { recursive_union }))
assert_allocations(recursive_union, [[], [nil]]) => 0

assert_allocations(_String(length: 1..3), "abcdef") => 0
assert_allocations(_String(length: 1..3, empty?: false), "abcdef") => 0

assert_allocations(_Void, nil) => 0

class SignedAllocations
	extend Literal::Signatures

	sig(String, count: Integer) >> String
	def repeat(text, count:) = text

	sig(String, _Nilable(Integer), fill: _Nilable(String)) >> String
	def pad(text, width = nil, fill: nil) = text
end

signed = SignedAllocations.new

count_warm_allocations { signed.repeat("a", count: 2) }.tap do |n|
	puts "#{n} allocations for a signed method with required parameters"
end => 0

count_warm_allocations { signed.pad("a", fill: " ") }.tap do |n|
	puts "#{n} allocations for a signed method with an omitted optional positional"
end => 0

count_warm_allocations { signed.pad("a", 1, fill: " ") { nil } }.tap do |n|
	puts "#{n} allocations for a signed method given every optional argument"
end => 0
