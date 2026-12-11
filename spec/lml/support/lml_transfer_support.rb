# frozen_string_literal: true

# Document graph comparison shared by the transfer syntax specs.
module LmlTransferSupport
  # Defaults the model materialises on load; a rendering may omit them.
  def defaults
    { "visibility" => "public", "literal" => false, "is_derived" => false,
      "is_static" => false, "is_read_only" => false, "is_abstract" => false,
      "keyword" => "enumeration", "mixed_content" => false }
  end

  def graph(document)
    strip(document.to_hash)
  end

  # Only model defaults (and nil, which a rendering omits) are dropped;
  # literal payloads such as `value => []` or `{}` are compared as is.
  def strip(node)
    case node
    when Hash
      node.each_with_object({}) do |(key, value), result|
        next if defaults[key] == value || value.nil?

        # Serialized map literal keys may read back as strings.
        result[key.to_s] = strip(value)
      end
    when Array then node.map { |item| strip(item) }
    else node
    end
  end
end
