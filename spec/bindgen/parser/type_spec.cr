require "../../spec_helper"

private def parse(*args)
  Bindgen::Parser::Type.parse(*args)
end

# A function pointer type `int (*)(char)`, as the clang tool reports it.
private def function_pointer(pointer = 1, extents = [] of UInt64)
  prototype = Bindgen::Parser::Prototype.new(parse("int"), [parse("char")])
  Bindgen::Parser::Type.new(
    base_name: "int (char)", full_name: "int (*)(char)", const: false,
    reference: false, pointer: pointer, extents: extents, prototype: prototype,
  )
end

describe Bindgen::Parser::Type do
  describe "#decayed" do
    it "returns nil for base type" do # Rule 6
      parse("int").decayed.should be_nil
    end

    it "decays pointer depth" do # Rule 5
      parse("int **").decayed.should eq(parse("int *"))
      parse("int *").decayed.should eq(parse("int"))
    end

    it "decays reference" do # Rule 4
      parse("int *&").decayed.should eq(parse("int **"))
      parse("int &").decayed.should eq(parse("int *"))
    end

    it "decays const" do # Rule 3
      parse("const int *&").decayed.should eq(parse("int *&"))
      parse("const int &").decayed.should eq(parse("int &"))
      parse("const int *").decayed.should eq(parse("int *"))
      parse("const int").decayed.should eq(parse("int"))
    end

    it "decays arrays" do # Rule 2
      parse("int [4]").decayed.should eq(parse("int"))
      parse("int *[4]").decayed.should eq(parse("int *"))
      parse("int [4][3]").decayed.should eq(parse("int [3]"))
      parse("int *[4][3]").decayed.should eq(parse("int *[3]"))
    end

    it "decays pointers and references to arrays" do # Rule 1
      parse("int (&)[4]").decayed.should eq(parse("int (*)[4]"))
      parse("int (*)[4]").decayed.should eq(parse("int [4]"))
      parse("const int *(*)[4][3]").decayed.should eq(parse("const int *[4][3]"))
      parse("int (*&)[4]").decayed.should eq(parse("int (**)[4]"))
    end
  end

  describe "#prototype" do
    it "is kept by derived types" do
      type = function_pointer(pointer: 2, extents: [2u64])
      prototype = type.prototype
      prototype.should_not be_nil
      type.decayed.try(&.prototype).should eq(prototype)
      type.remove_all_extents.prototype.should eq(prototype)
      type.make_pointer_nilable.try(&.prototype).should eq(prototype)
      parse("T *").substitute("T", function_pointer).prototype.should eq(prototype)
      Bindgen::Parser::Argument.new("a", type).prototype.should eq(prototype)
    end

    it "tells function types apart" do
      function_pointer.should_not eq(parse("int (char)", 1))
    end
  end

  describe "#function_pointer?" do
    it "is true for a pointer to a function" do
      function_pointer.function_pointer?.should be_true
    end

    it "is false for anything else" do
      function_pointer(pointer: 2).function_pointer?.should be_false
      function_pointer(pointer: 2, extents: [2u64]).function_pointer?.should be_false
      parse("int *").function_pointer?.should be_false
    end
  end

  describe "#parse" do
    it "recognizes 'const int'" do
      type = parse("const int")
      type.const?.should be_true
      type.reference?.should be_false
      type.pointer.should eq(0)
      type.base_name.should eq("int")
      type.full_name.should eq("const int")
    end

    it "recognizes 'int *'" do
      type = parse("int *")
      type.const?.should be_false
      type.reference?.should be_false
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("int *")
    end

    it "recognizes 'int*'" do
      type = parse("int*")
      type.const?.should be_false
      type.reference?.should be_false
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("int *")
    end

    it "recognizes 'int &'" do
      type = parse("int &")
      type.const?.should be_false
      type.reference?.should be_true
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("int &")
    end

    it "recognizes 'int&'" do
      type = parse("int&")
      type.const?.should be_false
      type.reference?.should be_true
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("int &")
    end

    it "recognizes 'const int *'" do
      type = parse("const int *")
      type.const?.should be_true
      type.reference?.should be_false
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("const int *")
    end

    it "recognizes 'const int **&'" do
      type = parse("const int **&")
      type.const?.should be_true
      type.reference?.should be_true
      type.pointer.should eq(3)
      type.base_name.should eq("int")
      type.full_name.should eq("const int **&")
    end

    it "recognizes 'const int **'" do
      type = parse("const int **")
      type.const?.should be_true
      type.reference?.should be_false
      type.pointer.should eq(2)
      type.base_name.should eq("int")
      type.full_name.should eq("const int **")
    end

    it "recognizes 'int [4]'" do
      type = parse("int [4]")
      type.const?.should be_false
      type.reference?.should be_false
      type.extents.should eq([4] of UInt64)
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("int [4]")
    end

    it "recognizes 'int[4]'" do
      type = parse("int[4]")
      type.const?.should be_false
      type.reference?.should be_false
      type.extents.should eq([4] of UInt64)
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("int [4]")
    end

    it "recognizes 'int []'" do
      type = parse("int []")
      type.const?.should be_false
      type.reference?.should be_false
      type.extents.should eq([0] of UInt64)
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("int []")
    end

    it "recognizes 'int [4][3][2]'" do
      type = parse("int [4][3][2]")
      type.const?.should be_false
      type.reference?.should be_false
      type.extents.should eq([4, 3, 2] of UInt64)
      type.pointer.should eq(3)
      type.base_name.should eq("int")
      type.full_name.should eq("int [4][3][2]")
    end

    it "recognizes 'int [][3][2]'" do
      type = parse("int [][3][2]")
      type.const?.should be_false
      type.reference?.should be_false
      type.extents.should eq([0, 3, 2] of UInt64)
      type.pointer.should eq(3)
      type.base_name.should eq("int")
      type.full_name.should eq("int [][3][2]")
    end

    it "recognizes 'const int [4]'" do
      type = parse("const int [4]")
      type.const?.should be_true
      type.reference?.should be_false
      type.extents.should eq([4] of UInt64)
      type.pointer.should eq(1)
      type.base_name.should eq("int")
      type.full_name.should eq("const int [4]")
    end

    it "recognizes 'int * [4]'" do
      type = parse("int * [4]")
      type.const?.should be_false
      type.reference?.should be_false
      type.extents.should eq([4] of UInt64)
      type.pointer.should eq(2)
      type.base_name.should eq("int")
      type.full_name.should eq("int *[4]")
    end

    it "recognizes 'int (&) [4]'" do
      type = parse("int (&) [4]")
      type.const?.should be_false
      type.reference?.should be_true
      type.extents.should eq([4] of UInt64)
      type.array_pointer.should eq(1)
      type.pointer.should eq(2)
      type.c_array?.should be_false
      type.pointer_to_c_array?.should be_true
      type.reference_to_c_array?.should be_true
      type.base_name.should eq("int")
      type.full_name.should eq("int (&)[4]")
    end

    it "recognizes 'int [4] *'" do
      type = parse("int [4] *")
      type.const?.should be_false
      type.reference?.should be_false
      type.extents.should eq([4] of UInt64)
      type.array_pointer.should eq(1)
      type.pointer.should eq(2)
      type.c_array?.should be_false
      type.pointer_to_c_array?.should be_true
      type.reference_to_c_array?.should be_false
      type.base_name.should eq("int")
      type.full_name.should eq("int (*)[4]")
    end

    it "recognizes 'int (*)[4]'" do
      parse("int (*)[4]").should eq(parse("int [4] *"))
    end

    it "recognizes 'const float (&)[3][3]'" do
      type = parse("const float (&)[3][3]")
      type.const?.should be_true
      type.reference?.should be_true
      type.extents.should eq([3, 3] of UInt64)
      type.array_pointer.should eq(1)
      type.pointer.should eq(3)
      type.base_name.should eq("float")
      type.full_name.should eq("const float (&)[3][3]")
    end

    it "recognizes 'int *(*&)[4]'" do
      type = parse("int *(*&)[4]")
      type.reference?.should be_true
      type.extents.should eq([4] of UInt64)
      type.array_pointer.should eq(2)
      type.pointer.should eq(4)
      type.base_name.should eq("int")
      type.full_name.should eq("int *(*&)[4]")
    end

    it "recognizes `Container<>`" do
      type = parse("Container<>")
      type.base_name.should eq("Container<>")
      type.full_name.should eq("Container<>")
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container")
      template.try(&.full_name).should eq("Container<>")
      template.try(&.arguments.empty?).should be_true
    end

    it "recognizes `Container<int>`" do
      type = parse("Container<int>")
      type.base_name.should eq("Container<int>")
      type.full_name.should eq("Container<int>")
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container")
      template.try(&.full_name).should eq("Container<int>")
      template.try(&.arguments.size).should eq(1)
      template.try(&.arguments[0]).should eq(parse("int"))
    end

    it "recognizes `Container<const int *>`" do
      type = parse("Container<const int *>")
      type.base_name.should eq("Container<const int *>")
      type.full_name.should eq("Container<const int *>")
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container")
      template.try(&.full_name).should eq("Container<const int *>")
      template.try(&.arguments.size).should eq(1)
      template.try(&.arguments[0]).should eq(parse("const int *"))
    end

    it "recognizes `Container<int, bool>`" do
      type = parse("Container<int, bool>")
      type.base_name.should eq("Container<int, bool>")
      type.full_name.should eq("Container<int, bool>")
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container")
      template.try(&.full_name).should eq("Container<int, bool>")
      template.try(&.arguments.size).should eq(2)
      template.try(&.arguments[0]).should eq(parse("int"))
      template.try(&.arguments[1]).should eq(parse("bool"))
    end

    it "recognizes `Container<Container<int> >`" do
      type = parse("Container<Container<int> >")
      type.base_name.should eq("Container<Container<int> >")
      type.full_name.should eq("Container<Container<int> >")
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container")
      template.try(&.full_name).should eq("Container<Container<int> >")
      template.try(&.arguments.size).should eq(1)
      template.try(&.arguments[0]).should eq(parse("Container<int>"))
    end

    it "recognizes `Container<Container<int>>`" do
      type = parse("Container<Container<int>>")
      type.base_name.should eq("Container<Container<int>>")
      type.full_name.should eq("Container<Container<int>>")
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container")
      template.try(&.full_name).should eq("Container<Container<int> >")
      template.try(&.arguments.size).should eq(1)
      template.try(&.arguments[0]).should eq(parse("Container<int>"))
    end

    it "recognizes `Container<const Container<int> &>`" do
      type = parse("Container<const Container<int> &>")
      type.base_name.should eq("Container<const Container<int> &>")
      type.full_name.should eq("Container<const Container<int> &>")
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container")
      template.try(&.full_name).should eq("Container<const Container<int> &>")
      template.try(&.arguments.size).should eq(1)
      template.try(&.arguments[0]).should eq(parse("const Container<int> &"))
    end

    it "recognizes the member of an instantiation `Container<int>::Item`" do
      type = parse("const Container<int>::Item &")
      type.const?.should be_true
      type.reference?.should be_true
      type.base_name.should eq("Container<int>::Item")
      type.full_name.should eq("const Container<int>::Item &")
      type.template.should be_nil # Like the clang tool reports it
    end

    it "recognizes a template member of an instantiation" do
      type = parse("Container<Item<int>>::Pair<Item<bool>, char> *")
      type.base_name.should eq("Container<Item<int>>::Pair<Item<bool>, char>")
      type.pointer.should eq(1)
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container<Item<int> >::Pair")
      template.try(&.full_name).should eq("Container<Item<int> >::Pair<Item<bool>, char>")
      template.try(&.arguments).should eq([parse("Item<bool>"), parse("char")])
    end

    it "recognizes the member of an instantiation as argument" do
      type = parse("List<Container<int>::Item, bool>")
      type.template.try(&.base_name).should eq("List")
      type.template.try(&.arguments).should eq([parse("Container<int>::Item"), parse("bool")])
    end

    it "recognizes non-type arguments in `Container<int,-4>`" do
      type = parse("Container<int,-4>")
      type.base_name.should eq("Container<int,-4>")
      template = type.template
      template.should_not be_nil
      template.try(&.base_name).should eq("Container")
      template.try(&.full_name).should eq("Container<int, -4>")
      template.try(&.arguments.size).should eq(2)
      template.try(&.arguments[0]).should eq(parse("int"))
      template.try(&.arguments[1].full_name).should eq("-4")
      template.try(&.mangled_name).should eq("int__4")
    end

    it "supports pointer depth offset" do
      parse("int", 1).pointer.should eq(1)
      parse("int *", 1).pointer.should eq(2)

      # don't add offset to template argument types
      type = parse("Container<int>", 1)
      type.pointer.should eq(1)
      type.template_arguments[0].pointer.should eq(0)
    end
  end

  describe "#substitute" do
    it "keeps the extents of an array replacement" do
      type = parse("T").substitute("T", parse("int [4]"))
      type.extents.should eq([4] of UInt64)
      type.pointer.should eq(1)
      type.full_name.should eq("int [4]")
    end

    it "appends the extents of an array replacement" do
      type = parse("T [2]").substitute("T", parse("int [4]"))
      type.extents.should eq([2, 4] of UInt64)
      type.pointer.should eq(2)
      type.full_name.should eq("int [2][4]")
    end

    it "points to an array replacement" do
      parse("T *").substitute("T", parse("int [4]")).should eq(parse("int (*)[4]"))
      parse("const T &").substitute("T", parse("int [4]")).should eq(parse("const int (&)[4]"))
      parse("T &").substitute("T", parse("int (&)[4]")).should eq(parse("int (&)[4]"))
      parse("T *").substitute("T", parse("int (*)[4]")).should eq(parse("int (**)[4]"))
    end

    it "replaces `T` with another type" do
      parse("T").substitute("T", parse("int")).should eq(parse("int"))
      parse("U").substitute("T", parse("int")).should eq(parse("U"))
    end

    it "combines const-ness" do
      parse("const T").substitute("T", parse("int")).should eq(parse("const int"))
      parse("T").substitute("T", parse("const int")).should eq(parse("const int"))
      parse("const T").substitute("T", parse("const int")).should eq(parse("const int"))
    end

    it "combines references" do
      parse("T").substitute("T", parse("int &")).should eq(parse("int &"))
      parse("T &").substitute("T", parse("int")).should eq(parse("int &"))
      parse("T &").substitute("T", parse("int &")).should eq(parse("int &"))
    end

    it "combines pointers" do
      parse("T").substitute("T", parse("int *")).should eq(parse("int *"))
      parse("T *").substitute("T", parse("int")).should eq(parse("int *"))
      parse("T").substitute("T", parse("int **")).should eq(parse("int **"))
      parse("T *").substitute("T", parse("int *")).should eq(parse("int **"))
      parse("T **").substitute("T", parse("int")).should eq(parse("int **"))
    end

    it "combines mixtures of references and pointers" do
      parse("T &").substitute("T", parse("int *")).should eq(parse("int *&"))
      parse("T *").substitute("T", parse("int &")).should eq(parse("int *"))

      parse("T").substitute("T", parse("int *&")).should eq(parse("int *&"))
      parse("T *").substitute("T", parse("int *&")).should eq(parse("int **"))
      parse("T &").substitute("T", parse("int *&")).should eq(parse("int *&"))

      parse("T *&").substitute("T", parse("int")).should eq(parse("int *&"))
      parse("T *&").substitute("T", parse("int *")).should eq(parse("int **&"))
      parse("T *&").substitute("T", parse("int &")).should eq(parse("int *&"))
      parse("T *&").substitute("T", parse("int *&")).should eq(parse("int **&"))
    end

    it "replaces `T` in template arguments" do
      parse("Ref<T>").substitute("T", parse("int")).should eq(parse("Ref<int>"))
      parse("Ref<Ref<T>, T>").substitute("T", parse("int")).should eq(parse("Ref<Ref<int>, int>"))

      parse("Ref<T>").substitute("Ref", parse("int")).should eq(parse("Ref<T>"))
    end

    it "replaces `T` with another template type" do
      parse("T").substitute("T", parse("U<int>")).should eq(parse("U<int>"))
      parse("U<T, T>").substitute("T", parse("U<int>")).should eq(parse("U<U<int>, U<int> >"))
    end

    it "accepts multiple simultaneous replacements" do
      substs = {"T" => parse("int"), "U" => parse("char")}
      parse("T").substitute(substs).should eq(parse("int"))
      parse("U").substitute(substs).should eq(parse("char"))
      parse("T<T, U>").substitute(substs).should eq(parse("T<int, char>"))

      substs = {"X" => parse("Y"), "Y" => parse("X")}
      parse("T<X, Y>").substitute(substs).should eq(parse("T<Y, X>"))
    end
  end
end

describe Bindgen::Parser::Type do
  describe ".parse" do
    it "marks fundamental types as built-in" do
      %w[int bool void char double float].each do |name|
        Bindgen::Parser::Type.parse(name).builtin?.should be_true
      end
      ["unsigned int", "long long", "unsigned long long int", "signed char", "long double", "char16_t", "const int &", "unsigned char *"].each do |name|
        Bindgen::Parser::Type.parse(name).builtin?.should be_true
      end
      ["QString", "std::string", "Foo *", "std::vector<int>", "int32_t", "size_t"].each do |name|
        Bindgen::Parser::Type.parse(name).builtin?.should be_false
      end
    end
  end

  describe "#referenced_pointer" do
    it "drops the reference" do
      {"Foo *&" => "Foo *", "const Foo **&" => "const Foo **"}.each do |reference, pointer|
        type = parse(reference)
        type.reference_to_pointer?.should be_true
        type.referenced_pointer.should eq(parse(pointer))
      end
      parse("Foo &").reference_to_pointer?.should be_false
    end
  end
end
