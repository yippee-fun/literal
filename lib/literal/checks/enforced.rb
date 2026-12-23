# frozen_string_literal: true

# Included into every class that extends Literal::Properties.
module Literal::Checks::Enforced
	# Called from every construction path once each value is assigned and type
	# checked. A writer passes `only` and the prospective value, narrowing to
	# the checks that read its property and judging the value before it is
	# stored, so a failure leaves the object untouched. Values are read straight
	# out of storage rather than through readers, which a shape need not declare
	# at all.
	private def __literal_run_checks__(only = nil, written = nil)
		shape = __literal_class__
		return if shape.literal_checks.empty?

		errors = Literal::Checks::Collector.new
		properties = shape.literal_properties

		Literal::Checks::Checker.run_checks(shape, errors, only:) do |name|
			if name == only
				written
			else
				__literal_ivar_get__(properties[name].__ivar__)
			end
		end

		return unless errors.any?

		Literal::CheckError.raise_trimmed(shape:, errors: errors.to_errors)
	end
end
