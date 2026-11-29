# frozen_string_literal: true

require "date"

module Lutaml
  module Model
    module Type
      class Date < Value
        # Matches timezone suffix in date strings: Z, +HH:MM, -HH:MM
        TIMEZONE_RE = /(Z|[+-]\d{2}:\d{2})\s*$/

        def self.cast(value, _options = {})
          return super if Utils.uninitialized?(value)
          return nil if value.nil?

          case value
          when ::DateTime
            # Precision is the value: keep the time-of-day verbatim.
            # Truncating here (or in serialize below) silently drops
            # time components the consumer round-trips (issue #1256).
            value
          when ::Time
            value.to_date
          when ::Date
            value
          else
            str = value.to_s
            tz_match = str.match(TIMEZONE_RE)
            if tz_match
              if str.sub(TIMEZONE_RE, "").include?(":")
                # Time-of-day present: DateTime.parse keeps both the
                # time and the zone (a bare date+zone loses the zone).
                ::DateTime.parse(str)
              else
                date = ::Date.parse(str.sub(TIMEZONE_RE, ""))
                offset = parse_timezone(tz_match[1])
                ::DateTime.new(date.year, date.month, date.mday, 0, 0, 0, offset)
              end
            else
              ::Date.parse(str)
            end
          end
        rescue ArgumentError
          nil
        end

        # xs:date for date-only values; the full ISO 8601 dateTime form
        # when the value is a ::DateTime — cast and serialize agree, so
        # a time carried into the type survives the round-trip.
        def self.serialize(value)
          return nil if value.nil?

          value.is_a?(::DateTime) ? DateTime.format_datetime_iso8601(value) : value.iso8601
        end

        # Default XSD type for Date
        #
        # @return [String] xs:date
        def self.default_xsd_type
          "xs:date"
        end

        # Parse timezone string to Rational offset (fraction of day)
        #
        # @param tz [String] timezone string (Z, +HH:MM, -HH:MM)
        # @return [Rational] offset as fraction of day
        def self.parse_timezone(offset_str)
          return Rational(0) if offset_str == "Z"

          sign = offset_str.start_with?("-") ? -1 : 1
          parts = offset_str.delete("+-").split(":")
          hours = parts[0].to_i
          minutes = parts[1].to_i
          Rational(sign * ((hours * 60) + minutes), 1440)
        end
      end
    end
  end
end
