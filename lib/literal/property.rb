# frozen_string_literal: true

class Literal::Property
	# Consts come first, so defaults and coercions can read them.
	ORDER = { :const => 0, :positional => 1, :* => 2, :keyword => 3, :** => 4, :& => 5 }.freeze
	# What Ruby accepts as a local variable, which every generated parameter is.
	# `_1` to `_9` are reserved for numbered block parameters.
	NAME_PATTERN = /\A(?!_[1-9]\z)[a-z_\p{^ASCII}&&[^\p{Lu}\p{Lt}]][a-zA-Z0-9_\p{^ASCII}]*\z/
	RUBY_KEYWORDS = %i[__ENCODING__ __FILE__ __LINE__ alias and begin break case class def do else elsif end ensure false for if in module next nil not or redo rescue retry return self super then true undef unless until when while yield].to_h { |k| [k, "__#{k}__"] }.freeze

	VISIBILITY_OPTIONS = Set[false, :private, :protected, :public].freeze
	VISIBILITY_ORDER = { false => 0, :private => 1, :protected => 2, :public => 3 }.freeze
	KIND_OPTIONS = Set[:positional, :*, :keyword, :**, :&, :const].freeze

	include Comparable

	# Whether a generated parameter keeps its name's encoding. TruffleRuby reads
	# all code as UTF-8, so there a name in another encoding can't be one.
	NAMES_KEEP_ENCODING = Module.new.module_eval(<<~RUBY.encode(Encoding::ISO_8859_1), __FILE__, __LINE__ + 1)
		instance_method(def probe(café:) = nil).parameters.dig(0, 1).encoding == Encoding::ISO_8859_1
	RUBY

	def self.valid_name?(name)
		Symbol === name &&
			(NAMES_KEEP_ENCODING || name.name.ascii_only? || name.encoding == Encoding::UTF_8) &&
			NAME_PATTERN.match?(name.name.encode(Encoding::UTF_8))
	rescue EncodingError
		false
	end

	def initialize(name:, type:, kind:, reader:, writer:, predicate:, default:, description:, coercion:, seal: nil)
		@name = name
		@type = type
		@kind = kind
		@reader = reader
		@writer = writer
		@predicate = predicate
		@default = default
		@description = description
		@coercion = coercion
		@seal = seal
		@__ivar__ = :"@#{name.name}"
	end

	attr_reader :name, :type, :kind, :reader, :writer, :predicate, :default, :description, :coercion, :seal

	def optional?
		default? || undefinable? || nil_default?
	end

	# Whether an omitted value is nil, because the type accepts nil. A bare
	# `_Deferred` isn't asked: that would materialize it when the property is
	# declared, before the constant it names may exist. It is required, and
	# `_Nilable(_Deferred { … })` makes it optional.
	def nil_default?
		!(Literal::Types::DeferredType === @type) && @type === nil
	end

	# Whether the type is a union containing the exact `Literal::Undefined`
	# object — the shape `_Optional` builds — i.e. the value may be omitted.
	# Containment, not `===`: the sentinel is a truthy object, so types like
	# `_Truthy` merely match it without meaning "omittable". Blocks are
	# excluded because Ruby resolves an omitted block to `nil`, so a block
	# parameter can never receive `Literal::Undefined`.
	def undefinable?
		:& != @kind && Literal::Types::UnionType === @type && @type.optional?
	end

	def required?
		!optional?
	end

	def keyword?
		@kind == :keyword
	end

	def positional?
		@kind == :positional
	end

	def splat?
		@kind == :*
	end

	def double_splat?
		@kind == :**
	end

	def block?
		@kind == :&
	end

	def const?
		@kind == :const
	end

	# The instance variable this property is stored in. Generated code writes
	# `@name` literally; this is for the runtime paths that cannot.
	attr_reader :__ivar__

	def default?
		return true if splat? || double_splat?
		nil != @default
	end

	def description?
		!!@description
	end

	def param
		case @kind
		when :*
			"*#{escaped_name}"
		when :**
			"**#{escaped_name}"
		when :&
			"&#{escaped_name}"
		when :positional
			escaped_name
		when :keyword
			"#{@name.name}:"
		when :const
			nil
		else
			raise "You should never see this error."
		end
	end

	def <=>(other)
		ORDER[@kind] <=> ORDER[other.kind]
	end

	# An unset value isn't input yet, so it passes through coercions and seals.
	# Only a property whose type admits the sentinel can be unset.
	def coerce(value, context:)
		return value if Literal::Undefined == value && undefinable?

		Literal::INSTANCE_EXEC.bind_call(context, value, &@coercion)
	end

	def apply_seal(value)
		return value if Literal::Undefined == value && undefinable?

		@seal.call(value)
	end

	def ruby_keyword?
		!!RUBY_KEYWORDS[@name]
	end

	def escaped_name
		RUBY_KEYWORDS[@name] || @name.name
	end

	def default_value(receiver)
		case @default
			when Proc then Literal::INSTANCE_EXEC.bind_call(receiver, &@default)
			else @default
		end
	end

	def check(value, &)
		raise ArgumentError.new("Cannot check type without a block") unless block_given?

		Literal.check(value, @type, &)
	end

	def check_writer(receiver, value)
		Literal.check(value, @type) { |c| c.fill_receiver(receiver:, method: "##{@name.name}=(value)") }
	end

	def check_with(receiver, value)
		Literal.check(value, @type) { |c| c.fill_receiver(receiver:, method: "#with", label: @name.name) }
	end

	def check_initializer(receiver, value)
		Literal.check(value, @type) { |c| c.fill_receiver(receiver:, method: "#initialize", label: param) }
	end

	# attr_reader rather than a def: Ruby and YJIT read the ivar directly
	# instead of making a method call.
	def generate_reader_method(buffer = +"")
		buffer <<
			(@reader ? @reader.name : "public") <<
			" attr_reader :" <<
			@name.name <<
			"\n"
	end

	def generate_writer_method(buffer = +"", checked: false)
		buffer <<
			(@writer ? @writer.name : "public") <<
			" def " <<
			@name.name <<
			"=(value)\n" <<
			"  __property__ = PROPERTIES[:" <<
			@name.name <<
			"]\n"

		if @coercion
			buffer << "  value = __property__.coerce(value, context: self)\n"
		end

		if @seal
			buffer << "  value = __property__.apply_seal(value)\n"
		end

		buffer << "  __property__.check_writer(self, value) unless __property__.type === value\n"

		if checked
			# Judged before it is written, against the prospective value standing
			# in this property's place — so a check that fails, or raises out of a
			# bug, leaves the object untouched. A write must not half-happen.
			buffer << "  __literal_run_checks__(:" << @name.name << ", value)\n"
		end

		buffer << "  @" << @name.name << " = value\n"

		buffer <<
			"rescue ::Literal::TypeError => error\n  error.set_backtrace(::Kernel.caller(1))\n  ::Kernel.raise\n" <<
			"end\n"
	end

	def generate_predicate_method(buffer = +"")
		buffer <<
			(@predicate ? @predicate.name : "public") <<
			" def " <<
			@name.name <<
			"?\n"

		# The Undefined sentinel is truthy, so an unset optional property has
		# to answer false explicitly. Properties that can never hold it skip
		# the extra comparison.
		if undefinable?
			buffer <<
				"  ::Literal::Undefined != @" <<
				@name.name <<
				" && !!@" <<
				@name.name <<
				"\n"
		else
			buffer <<
				"  !!@" <<
				@name.name <<
				"\n"
		end

		buffer << "end\n"
	end

	# `local` is the variable holding this property's value, and
	# `property_local` the one holding this property — names the schema
	# chose so that no property's name collides with them.
	def generate_initializer_handle_property(buffer, local:, property_local:)
		buffer << "  # " << @name.name << "\n"

		if const?
			buffer << "  @" << @name.name << " = PROPERTIES[:" << @name.name << "].default\n"
			return buffer
		end

		buffer << "  " << property_local << " = PROPERTIES[:" << @name.name << "]\n"

		if @kind == :keyword && ruby_keyword?
			buffer << "  " << local << " = ::Kernel.binding.local_variable_get(:" << @name.name << ")\n"
		end

		if default?
			buffer << "  if " << ((@kind == :&) ? "nil" : "::Literal::Undefined") << " == " << local << "\n"
			buffer << "    " << local << " = " << property_local << ".default_value(self)\n"
			buffer << "  end\n"
		end

		if @coercion
			buffer << "  " << local << " = " << property_local << ".coerce(" << local << ", context: self)\n"
		end

		if @seal
			buffer << "  " << local << " = " << property_local << ".apply_seal(" << local << ")\n"
		end

		# The match is tested inline; check_initializer only runs to raise.
		buffer << "  " << property_local << ".check_initializer(self, " << local << ") unless " << property_local << ".type === " << local << "\n"
		buffer << "  @" << @name.name << " = " << local << "\n"
	end
end
