module ActionController
  module OpenApi
    class SchemaCheck
      # What `action_controller_openapi:check` prints.
      #
      # @api private
      class Report
        FORMATS = %w[text json].freeze

        def initialize(check)
          @check = check
        end

        def to_s(format = "text")
          format == "json" ? "#{JSON.pretty_generate(@check.problems.map(&:to_h))}\n" : text
        end

        private

        def text
          files = @check.problems.group_by(&:file).map { |file, problems| "#{file}\n#{problems.map { |problem| entry(problem) }.join}\n" }
          "#{files.join}#{summary}\n"
        end

        def entry(problem)
          heading = format("  %-8<severity>s %-20<id>s %<pointer>s", problem.to_h.slice(:severity, :id, :pointer)).rstrip
          "#{heading}\n#{problem.message.lines(chomp: true).map { |line| "           #{line}\n" }.join}"
        end

        def summary
          errors, warnings = @check.problems.partition(&:error?)
          "#{count(@check.files.size, "schema file")} checked: #{count(errors.size, "error")}, #{count(warnings.size, "warning")}"
        end

        def count(number, noun)
          "#{number} #{noun}#{"s" unless number == 1}"
        end
      end
    end
  end
end
