require "./spec_helper"

private ROOT = "#{__DIR__}/.."

# The YAML examples of *document*, by line number.
private def yaml_examples(document)
  source = File.read("#{ROOT}/#{document}")
  examples = [] of {Int32, String}
  source.scan(/^```yaml\n(.*?)^```/m) { |match| examples << {source[0, match.begin].count('\n') + 1, match[1]} }
  examples
end

# The processors listed under `processors:` in *yaml*.
private def processors_of(yaml)
  YAML.parse(yaml)["processors"].as_a.map(&.as_s)
end

describe "the documents" do
  it "have valid YAML examples" do
    %w[README.md CONFIGURATION.md SPEC.md].each do |document|
      yaml_examples(document).each do |line, yaml|
        YAML.parse(yaml)
      rescue error : YAML::ParseException
        fail "#{document}:#{line}: #{error.message}"
      end
    end

    YAML.parse(File.read("#{ROOT}/TEMPLATE.yml"))
  end

  it "list the default processors" do
    _, example = yaml_examples("CONFIGURATION.md").find! { |_, yaml| yaml.starts_with?("processors:") }
    processors_of(example).should eq(Bindgen::Processor::DEFAULT_CHAIN)

    template = processors_of(File.read("#{ROOT}/TEMPLATE.yml"))
    (template - ["block_overloads"]).should eq(Bindgen::Processor::DEFAULT_CHAIN)
  end

  it "have tables of contents linking to their headings" do
    %w[README.md CONFIGURATION.md].each do |document|
      source = File.read("#{ROOT}/#{document}")
      contents = source[/<!--ts-->(.*?)<!--te-->/m, 1]? || source[/<!--ts-->(.*?)\n\n/m, 1]
      seen = Hash(String, Int32).new(0)
      headings = source.gsub(/^```.*?^```/m, "").scan(/^#+ ([^\n]+)$/m).map do |match|
        anchor = match[1].downcase.gsub(/[^\w\- ]/, "").tr(" ", "-")
        count = seen[anchor]
        seen[anchor] += 1
        count.zero? ? anchor : "#{anchor}-#{count}"
      end

      links = contents.scan(/\(#(.+?)\)/).map(&.[1])
      (links - headings).should be_empty
      (headings - links - ["bindgen", "installation", "table-of-contents", "configuration-reference"]).should be_empty
    end
  end
end
