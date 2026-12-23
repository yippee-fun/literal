# frozen_string_literal: true

# @api private
class Literal::Types::ConstraintType
	include Literal::Type

	def initialize(object_constraints, property_constraints)
		@object_constraints = Literal::Freezing.frozen_member(object_constraints)
		@property_constraints = Literal::Freezing.frozen_member(property_constraints)
		@property_list = @property_constraints.map(&:freeze).freeze
		# A class narrowed by one more constraint, as in _Integer(0..), is common
		# enough to match without the loop.
		@pair = @object_constraints.size == 2 && @property_list.empty?
		@first, @second = @object_constraints
		# And one constrained by one property, as in _String(length: 1..).
		@single = @object_constraints.size == 1 && @property_list.size == 1
		@property_name, @property_type = @property_list.first
		@hash = literal_hash(Literal::Types::ConstraintType, @object_constraints, @property_constraints)
		freeze
	end

	attr_reader :object_constraints
	attr_reader :property_constraints
	attr_reader :hash

	def ==(other)
		Literal::Types::ConstraintType === other &&
			@object_constraints == other.object_constraints &&
			@property_constraints == other.property_constraints
	end

	def eql?(other)
		Literal::Types::ConstraintType === other &&
			Literal.member_eql?(@object_constraints, other.object_constraints) &&
			Literal.member_eql?(@property_constraints, other.property_constraints)
	end

	def literal_child_types
		return enum_for(__method__) unless block_given?

		@object_constraints.each { |type| yield type }
		@property_constraints.each_value { |type| yield type }
	end

	def inspect
		"_Constraint(#{inspect_constraints})"
	end

	def ===(value)
		# Two call sites, so each caches the one === it calls; in a loop they
		# share a site, and every call misses.
		return !!(@first === value && @second === value) if @pair
		return @first === value && property_match?(@property_name, @property_type, value) if @single

		object_constraints = @object_constraints

		i, len = 0, object_constraints.size
		while i < len
			return false unless object_constraints[i] === value
			i += 1
		end

		properties = @property_list

		i, len = 0, properties.size
		while i < len
			name, type = properties[i]
			return false unless property_match?(name, type, value)

			i += 1
		end

		true
	end

	# Apart from ===, and with no `return`: on Ruby 4.1, one inside a method with
	# a rescue clause allocates.
	private def property_match?(name, type, value)
		!!(type === value.public_send(name))
	rescue NoMethodError => e
		raise unless e.name == name && e.receiver == value
		false
	end

	def literal_supertype_of?(other, context:)
		case other
		when Literal::Types::ConstraintType
			other_object_constraints = other.object_constraints
			return false unless @object_constraints.all? do |constraint|
				other_object_constraints.any? { |c| Literal.subtype?(c, constraint, context:) }
			end

			other_property_constraints = other.property_constraints
			return false unless @property_constraints.all? do |k, v|
				(other_property_constraints.key?(k) && Literal.subtype?(other_property_constraints[k], v, context:)) ||
					other_object_constraints.any? { |constraint| constraint_property_subtype?(constraint, k, v, context:) } ||
					boolean_predicate_subtype?(other, k, v, context:)
			end

			true
		when Literal::Types::FrozenType
			# The only property _Frozen can vouch for is frozen?.
			@property_constraints.all? { |property, type| :frozen? == property && Literal.subtype?(true, type, context:) } &&
				@object_constraints.all? { |constraint| Literal.subtype?(other.type, constraint, context:) }
		when Symbol, true, false, nil
			# These literals are == only to themselves, so each is its only value.
			self === other
		else
			# Property constraints can't be proven of types, nor of other literals,
			# which admit every value == to them ("a" == +"a", 1 == 1.0).
			@property_constraints.empty? &&
				@object_constraints.all? { |constraint| Literal.subtype?(other, constraint, context:) }
		end
	end

	def literal_subtype_of?(other, context:)
		@object_constraints.any? { |constraint| Literal.subtype?(constraint, other, context:) } ||
			@property_constraints.any? { |property, type| property_entails_type?(property, type, other, context:) }
	end

	def record_literal_type_errors(context)
		@object_constraints.each do |constraint|
			next if constraint === context.actual

			context.add_child(label: inspect, expected: constraint, actual: context.actual)
		end

		@property_constraints.each do |property, constraint|
			next unless context.actual.respond_to?(property)
			actual = context.actual.public_send(property)
			next if constraint === actual

			context.add_child(label: ".#{property}", expected: constraint, actual:)
		end
	end

	private def inspect_constraints
		[inspect_object_constraints, inspect_property_constraints].compact.join(", ")
	end

	private def inspect_object_constraints
		if @object_constraints.length > 0
			@object_constraints.map(&:inspect).join(", ")
		end
	end

	private def inspect_property_constraints
		if @property_constraints.length > 0
			@property_constraints.map { |k, t| "#{k}: #{t.inspect}" }.join(", ")
		end
	end

	# Some property constraints prove class membership: any Numeric where
	# integer? is truthy is an Integer, so _Constraint(10, integer?: _Truthy)
	# <= Integer. The constraint must admit only truthy values and the
	# receiver must be bounded by the fact's receiver, or it proves nothing.
	private def property_entails_type?(property, type, other, context:)
		facts = Literal::Types::PredicateFacts[property]
		return false unless facts
		return false unless Literal.subtype?(type, Literal::Types::TruthyType::Instance, context:)

		facts.any? do |receiver, knowledge|
			(entailed = knowledge[:entails]) &&
				@object_constraints.any? { |constraint| Literal.subtype?(constraint, receiver, context:) } &&
				Literal.subtype?(entailed, other, context:)
		end
	end

	# A predicate known to return only booleans can only produce the booleans
	# the other constraint admits, so the requirement reduces to admitting
	# each of those.
	private def boolean_predicate_subtype?(other, property, type, context:)
		facts = Literal::Types::PredicateFacts[property]
		return false unless facts

		other_type = other.property_constraints[property]
		return false unless other_type

		return false unless facts.any? do |receiver, knowledge|
			knowledge[:boolean] &&
				other.object_constraints.any? { |constraint| Literal.subtype?(constraint, receiver, context:) }
		end

		[true, false].all? { |result| !(other_type === result) || type === result }
	end

	# A bounded Range proves finite? returns exactly true, satisfying any
	# property constraint that admits true.
	private def constraint_property_subtype?(constraint, property, type, context:)
		case [constraint, property]
		in [Range, :finite?]
			finite_range?(constraint) && Literal.subtype?(true, type, context:)
		else
			false
		end
	end

	private def finite_range?(range)
		Numeric === range.begin && range.begin.finite? &&
			Numeric === range.end && range.end.finite?
	end

	freeze
end
