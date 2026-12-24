require "./spec_helper"

# Runs bindgen on `copy_structs_invalid.yml`, wrapping the classes *names* and
# copying their structure, and the *functions* matching a regular expression.
# Returns the exit code and the logged error messages.
private def copy_structures(*names, functions = nil) : {Int32, String}
  name = "copy_structs_invalid"
  path = "#{__DIR__}/#{name}.yml"

  yaml = String.build do |b|
    b << File.read(path)
    b << "\nclasses:\n"
    b << "  Wrapped: Wrapped\n"
    b << "  Point: Point\n"
    names.each do |type|
      b << "  #{type}: #{type}\n" unless type == "Wrapped"
    end

    b << "\nfunctions: { #{functions.inspect}: Taken }\n" if functions
    b << "\ntypes:\n"
    b << "  flag_t: { alias_for: bool }\n"
    b << "  Point: { copy_structure: true, generate_binding: false, generate_wrapper: false }\n"
    names.each do |type|
      b << "  #{type}: { copy_structure: true, generate_binding: false, generate_wrapper: false }\n"
    end
  end

  code = 0
  errors = Log::MemoryBackend.new
  Log.builder.bind("bindgen.*", :error, errors)

  begin
    Dir.cd(__DIR__) do
      ENV["SPEC_NAME"] = name
      config = Bindgen::ConfigReader.from_yaml(Bindgen::Configuration, yaml, path)
      code = Bindgen::Tool.new(__DIR__, config, show_stats: false).run!
    end
  ensure
    Log.builder.unbind("bindgen.*", :error, errors)
  end

  {code, errors.entries.join("\n", &.message)}
end

describe "copied structure validation" do
  it "accepts built-in, enumeration, copied and pointer members" do
    code, errors = copy_structures("Valid")
    errors.should eq("")
    code.should eq(0)

    output = File.read("#{__DIR__}/tmp/copy_structs_invalid.cr")
    output.should contain("point : Point\n")
    output.should contain("wrapped_ptr : Wrapped*\n")
    output.should contain("c_string : UInt8*\n")
  end

  it "accepts a member of an aliased built-in type" do
    code, errors = copy_structures("AliasMember")
    errors.should eq("")
    code.should eq(0)

    output = File.read("#{__DIR__}/tmp/copy_structs_invalid.cr")
    output.should contain("flag : Bool\n")
  end

  it "rejects a member pointing to an array of structures" do
    code, errors = copy_structures("ArrayPointerMember")
    code.should eq(1)
    errors.should contain(%(field "rows" can't be part of a lib struct, pointers to C arrays are only supported for complete arrays of built-in types))
  end

  it "rejects a reference member" do
    code, errors = copy_structures("ReferenceMember")
    code.should eq(1)
    errors.should contain(%(field "value" can't be part of a lib struct, it is a reference))
  end

  it "rejects a std::string member" do
    code, errors = copy_structures("StringMember")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "StringMember"))
    errors.should contain(%(field "name"))
    errors.should contain("std::string")
  end

  it "rejects a container member" do
    code, errors = copy_structures("ContainerMember")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "ContainerMember"))
    errors.should contain(%(field "mount_options"))
    errors.should contain("std::vector<std::string>")
  end

  it "rejects an instantiated container member" do
    code, errors = copy_structures("InstantiatedContainerMember")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "InstantiatedContainerMember"))
    errors.should contain(%(field "numbers"))
  end

  it "rejects a member of a class which isn't copied" do
    code, errors = copy_structures("WrappedMember")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "WrappedMember"))
    errors.should contain(%(field "wrapped"))
  end

  it "rejects an array member of a class which isn't copied" do
    code, errors = copy_structures("WrappedArrayMember")
    code.should eq(1)
    errors.should contain("Struct WrappedArrayMember: Field wrapped is a C array of user type")
  end

  it "rejects a pointer to an unknown type" do
    code, errors = copy_structures("UnknownPointerMember")
    code.should eq(1)
    errors.should contain("Struct UnknownPointerMember: Field opaque has unreachable type Opaque")
  end

  it "tells why a variadic function can't be bound directly" do
    code, errors = copy_structures(functions: "^variadic_.*")
    code.should eq(1)
    errors.should contain("must be directly bound, but its type variadic_code is converted, " \
                          "as it isn't configured in `classes:` or `enums:` at Test::Taken.variadic_c(")
    errors.should contain("must be directly bound, but it isn't an external `extern \"C\"` function " \
                          "at Test::Taken.variadic_cpp(")
  end

  it "reports each type which isn't configured once" do
    code, errors = copy_structures(functions: "^take_unknown.*")
    code.should eq(1)
    errors.lines.should eq([
      "The type unknown_t isn't configured, but used by Test::Taken.take_unknown(value, count) and 1 more",
      "The type unknown::kind_t isn't configured, but used by Test::Taken.take_unknown_kind(kind)",
      "List these types in `classes:` or `enums:`, or leave out what uses them by `ignore: true` in `types:`",
      "Found 2 errors.  Aborting.",
      "Internal error",
    ])
  end

  it "rejects such members in a union" do
    code, errors = copy_structures("ContainerUnion")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "ContainerUnion"))
    errors.should contain(%(field "numbers"))
  end

  it "rejects bit-fields sharing their storage with another member" do
    code, errors = copy_structures("BitFieldAfterMember")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "BitFieldAfterMember": The bit-field "bits" shares the storage of the member before it))

    code, errors = copy_structures("MemberAfterBitField")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "MemberAfterBitField": The field "c" shares the storage of the bit-fields before it))
  end

  it "rejects a bit-field of an enumeration" do
    code, errors = copy_structures("EnumBitField")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "EnumBitField": The bit-field "color" has the unsupported type Color))
  end

  it "rejects bit-fields of types other than integers and bool" do
    code, errors = copy_structures("Int128BitField")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "Int128BitField": The bit-field "c" has the unsupported type __int128))
  end

  it "rejects bit-fields in a packed structure" do
    code, errors = copy_structures("PackedBitFields")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "PackedBitFields": The bit-field "bits" is in a packed structure))
  end

  it "rejects packing Crystal can't express" do
    code, errors = copy_structures("PackedTwo")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "PackedTwo": It is packed by `#pragma pack(2)`, which Crystal can't express))

    code, errors = copy_structures("PackedUnion")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "PackedUnion": It is a packed union, which Crystal can't express))

    code, errors = copy_structures("PackedAligned")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "PackedAligned": It is packed, but not all of its members are, which Crystal can't express))

    code, errors = copy_structures("PackedMiddle")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "PackedMiddle": It is packed, but not all of its members are, which Crystal can't express))
  end

  it "accepts packing which doesn't move a member" do
    code, errors = copy_structures("PackedNoEffect")
    errors.should eq("")
    code.should eq(0)
  end

  it "rejects C++ accessors of bit-fields of an anonymous type" do
    code, errors = copy_structures("AnonymousBitFields")
    code.should eq(1)
    errors.should contain(%(Its bit-fields need `bit_fields: Inline`, as it is anonymous))
  end

  it "rejects a class which isn't trivially copyable" do
    %w[CopyConstructor Destructor VirtualMethod].each do |type|
      code, errors = copy_structures(type)
      code.should eq(1)
      errors.should contain(%(Can't copy structure of class "#{type}": It isn't trivially copyable))
    end
  end

  it "rejects a class which isn't standard-layout" do
    code, errors = copy_structures("Derived")
    code.should eq(1)
    errors.should contain(%(Can't copy structure of class "Derived": It isn't standard-layout))
  end

  it "accepts a member whose class is copied too" do
    code, errors = copy_structures("WrappedMember", "Wrapped")
    errors.should eq("")
    code.should eq(0)
  end
end
