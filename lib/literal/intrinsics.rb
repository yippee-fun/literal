# frozen_string_literal: true

# Core methods under names a shape's properties and methods won't replace, for
# the hot paths. Calling one is several times faster than bind_call.
# Included into every class that extends Literal::Properties.
# @api private
module Literal::Intrinsics
	define_method(:__literal_class__, ::Kernel.instance_method(:class))
	define_method(:__literal_freeze__, ::Kernel.instance_method(:freeze))
	define_method(:__literal_ivar_get__, ::Kernel.instance_method(:instance_variable_get))
	define_method(:__literal_ivar_set__, ::Kernel.instance_method(:instance_variable_set))
	define_method(:__literal_respond_to__, ::Kernel.instance_method(:respond_to?))

	# Protected, so one instance of a shape can call them on another.
	protected :__literal_class__, :__literal_ivar_get__
	private :__literal_freeze__, :__literal_ivar_set__, :__literal_respond_to__
end
