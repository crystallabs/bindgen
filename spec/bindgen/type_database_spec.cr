require "../spec_helper"

private def parse(*args)
  Bindgen::Parser::Type.parse(*args)
end

private def new_database
  Bindgen::TypeDatabase.new(Bindgen::TypeDatabase::Configuration.new, "boehmgc-cpp", with_builtins: false)
end

describe Bindgen::TypeDatabase do
  db = new_database
  db.add("CppType", cpp_type: "TheCppType", generate_wrapper: false)
  db.add("foo", crystal_type: "value")
  db.add("foo *", crystal_type: "pointer")
  db.add("bar", crystal_type: "bar-value")

  describe "the built-in types" do
    builtins = Bindgen::TypeDatabase.new(Bindgen::TypeDatabase::Configuration.new, "boehmgc-cpp")

    it "know the types of Qt" do
      builtins[parse("qreal")].binding_type.should eq("Float64")
      builtins[parse("ulong")].binding_type.should eq("LibC::ULong")
      builtins[parse("qint64")].binding_type.should eq("Int64")
    end
  end

  describe "type lookup" do
    context "type decay matching" do
      it "decays 'bar *' to 'bar'" do
        db[parse("bar *")].crystal_type.should eq("bar-value")
      end

      it "decays 'bar &' to 'bar'" do
        db[parse("bar *")].crystal_type.should eq("bar-value")
      end

      it "returns the rules themselves for a type decaying to them" do
        db[parse("bar *")].should be(db["bar"])
        db[parse("const bar &")].should be(db["bar"])
      end

      it "matches 'foo *' to 'foo *'" do
        db[parse("foo *")].crystal_type.should eq("pointer")
      end

      it "matches 'foo' to 'foo'" do
        db[parse("foo")].crystal_type.should eq("value")
      end
    end

    context "aliasing" do
      db.add_alias("Aliaser", alias_for: "Aliasee")
      db.add("Aliasee", crystal_type: "aliased-thing")

      it "detects recursive aliases" do
        expect_raises(Exception, /recursive type alias/i) do
          db.add_alias("Recursive", alias_for: "Recursive")
        end
        expect_raises(Exception, /recursive type alias/i) do
          db.add_alias("T", alias_for: "T *")
        end
        expect_raises(Exception, /recursive type alias/i) do
          db.add_alias("T", alias_for: "Temp<T>")
        end

        expect_raises(Exception, /recursive type alias/i) do
          db2 = new_database
          db2.add_alias("T", alias_for: "U")
          db2.add_alias("U", alias_for: "T")
        end
        expect_raises(Exception, /recursive type alias/i) do
          db2 = new_database
          db2.add_alias("T", alias_for: "U *")
          db2.add_alias("U", alias_for: "T *")
        end
      end

      it "finds aliased type-name" do
        db["Aliaser"].crystal_type.should eq("aliased-thing")
      end

      it "finds aliased type" do
        db[parse("Aliaser")].crystal_type.should eq("aliased-thing")
      end

      it "merges the rules of an aliased pointer with those of its base type" do
        db.add("Pointee", crystal_type: "pointee")
        db.add("Pointee *", binding_type: "Pointer")
        db.add_alias("PointeeAlias", alias_for: "Pointee")

        {"Pointee *", "PointeeAlias *"}.each do |name|
          db[parse(name)].binding_type.should eq("Pointer")
          db[parse(name)].crystal_type.should eq("pointee")
        end
      end

      it "finds recursive aliased type" do
        db.add_alias("Aliaserer", alias_for: "Aliaser")
        db[parse("Aliaserer")].crystal_type.should eq("aliased-thing")

        db.add("temp<Aliasee>", crystal_type: "temp-aliasee")
        db[parse("temp<Aliaserer>")].crystal_type.should eq("temp-aliasee")
      end
    end
  end

  describe "members of instantiations" do
    it "aren't found as the instantiation" do
      db.add("Outer<int>", crystal_type: "outer")
      db.add("Outer<int>::Inner", crystal_type: "inner")

      db["Outer<int>"].crystal_type.should eq("outer")
      db["Outer<int>::Inner"].crystal_type.should eq("inner")
      db["Outer<int>::Other"]?.should be_nil
    end
  end

  describe "#[]" do
    it "raises if type name not found" do
      expect_raises(KeyError) do
        db["DoesntExist"]
      end
    end

    it "raises if type not found" do
      expect_raises(KeyError) do
        db[parse("DoesntExist *")]
      end
    end
  end

  describe "#try_or" do
    context "the rule doesn't exist" do
      it "returns the default" do
        db.try_or("DoesntExist", "default", &.cpp_type).should eq("default")
      end

      it "supports false as default value" do
        db.try_or("", false, &.generate_wrapper?).should be_false
      end
    end

    context "the field is nil" do
      it "returns the default" do
        db.try_or("foo", "default", &.cpp_type).should eq("default")
      end
    end

    context "the rules exist and the field is set" do
      it "returns the field" do
        db.try_or("CppType", "default", &.cpp_type).should eq("TheCppType")
      end

      it "supports false as field value" do
        db.try_or("CppType", true, &.generate_wrapper?).should be_false
      end
    end
  end

  describe "#get_or_add" do
    it "returns the rules" do
      db.get_or_add("CppType").cpp_type.should eq("TheCppType")
    end

    it "creates and returns new rules" do
      db2 = new_database
      db2["NewRules"]?.should be_nil
      new_rules = db2.get_or_add("NewRules")
      db2["NewRules"]?.should be(new_rules)
    end
  end

  describe "#add_sparse_type" do
    config = Bindgen::TypeDatabase::Configuration.from_yaml(<<-YAML)
      Implicit: { sub_class: false }
      Explicit: { kind: Struct }
      YAML

    sparse = Bindgen::TypeDatabase.new(config, "boehmgc-cpp", with_builtins: false)
    sparse.add_sparse_type("Implicit", "Implicit", Bindgen::Parser::Type::Kind::Enum)
    sparse.add_sparse_type("Explicit", "Explicit", Bindgen::Parser::Type::Kind::Enum)
    sparse.add_sparse_type("New", "New", Bindgen::Parser::Type::Kind::Enum)

    it "sets the kind of a type configured without one" do
      sparse["Implicit"].kind.should eq(Bindgen::Parser::Type::Kind::Enum)
    end

    it "keeps an explicitly configured kind" do
      sparse["Explicit"].kind.should eq(Bindgen::Parser::Type::Kind::Struct)
    end

    it "sets the kind of a new type" do
      sparse["New"].kind.should eq(Bindgen::Parser::Type::Kind::Enum)
    end
  end

  describe "C arrays" do
    arrays = new_database
    arrays.add("Item", graph_node: Bindgen::Graph::Class.new(Bindgen::Parser::Class.new(name: "Item"), "Item"))
    arrays.add("Hidden", generate_wrapper: false)
    arrays.add("Color", kind: Bindgen::Parser::Type::Kind::Enum)
    arrays.add("Grid", copy_structure: true)

    builtin = Bindgen::Parser::Type.new(
      base_name: "int", full_name: "int [4]", const: false, reference: false,
      pointer: 1, builtin: true, extents: [4_u64],
    )

    describe "#c_array_supported?" do
      it "supports arrays of built-in types" do
        arrays.c_array_supported?(builtin).should be_true
      end

      it "supports arrays and references to arrays of other types by value" do
        %w[Item Color Grid].each do |name|
          arrays.c_array_supported?(parse("#{name} [3]")).should be_true
          arrays.c_array_supported?(parse("const #{name} (&)[3]")).should be_true
        end
      end

      it "doesn't support other arrays" do
        arrays.c_array_supported?(parse("Item []")).should be_false
        arrays.c_array_supported?(parse("Item *[3]")).should be_false
        arrays.c_array_supported?(parse("Item [3] *")).should be_false
        arrays.c_array_supported?(parse("Item [2][3]")).should be_false
        arrays.c_array_supported?(parse("Hidden [3]")).should be_false
        arrays.c_array_supported?(parse("Unknown [3]")).should be_false
      end
    end

    describe "#array_view?" do
      it "is true for arrays of wrapped classes" do
        arrays.array_view?(parse("Item [3]")).should be_true
        arrays.array_view?(parse("const Item [3]")).should be_true
      end

      it "is false for other arrays" do
        arrays.array_view?(builtin).should be_false
        arrays.array_view?(parse("Color [3]")).should be_false
        arrays.array_view?(parse("Grid [3]")).should be_false
        arrays.array_view?(parse("Item [2][3]")).should be_false
        arrays.array_view?(parse("Item (&)[3]")).should be_false
      end
    end
  end

  describe Bindgen::TypeDatabase::InstanceVariableConfig do
    it "sets the given options" do
      config = Bindgen::TypeDatabase::InstanceVariableConfig.new(rename: "foo", ignore: true, nilable: true)
      config.rename.should eq("foo")
      config.ignore.should be_true
      config.nilable.should be_true
    end
  end

  describe "TypeConfig#keep_alive" do
    config = Bindgen::TypeDatabase::Configuration.from_yaml(<<-YAML)
      List: { keep_alive: [addWidget, ^insert] }
      Hash: { keep_alive: { addWidget: [0, 2], insert: true, remove: false } }
      YAML

    it "keeps all arguments alive from a list" do
      config["List"].as(Bindgen::TypeDatabase::TypeConfig).keep_alive.should eq({
        /addWidget/ => nil, /^insert/ => nil,
      })
    end

    it "keeps the selected arguments alive from a hash" do
      config["Hash"].as(Bindgen::TypeDatabase::TypeConfig).keep_alive.should eq({
        /addWidget/ => [0, 2], /insert/ => nil, /remove/ => [] of Int32,
      })
    end
  end

  describe "TypeConfig#depends_on" do
    config = Bindgen::TypeDatabase::Configuration.from_yaml(<<-YAML)
      List: { depends_on: [^$] }
      Hash: { depends_on: { ^$: [0] } }
      YAML

    it "accepts the format of keep_alive" do
      config["List"].as(Bindgen::TypeDatabase::TypeConfig).depends_on.should eq({/^$/ => nil})
      config["Hash"].as(Bindgen::TypeDatabase::TypeConfig).depends_on.should eq({/^$/ => [0]})
    end
  end
end

private def build_method(name, args, const = false)
  arguments = args.map_with_index { |t, i| Bindgen::Parser::Argument.new("a#{i}", t) }
  Bindgen::Parser::Method.new(name, "Klass", parse("int"), arguments, const: const)
end

describe Bindgen::TypeDatabase::MethodPattern do
  int = parse("int")
  str_ref = parse("const QString &")
  ptr = parse("int *")

  describe ".normalize" do
    it "writes the signature like Parser::Method#signature" do
      norm = ->Bindgen::TypeDatabase::MethodPattern.normalize(String)
      norm.call("f(int,const QString&)").should eq("f(int, const QString &)")
      norm.call("f( int * , int**& )const").should eq("f(int *, int **&) const")
      norm.call("operator*(const QVector3D &, const QMatrix4x4 &)").should eq("operator*(const QVector3D &, const QMatrix4x4 &)")
      norm.call("f()").should eq("f()")
      norm.call("operator()(int,int) const").should eq("operator()(int, int) const")
    end
  end

  describe ".normalize of function and array pointers" do
    it "writes them like the clang tool" do
      {
        "f(void (*)(int), int)"            => "f(void (*)(int), int)",
        "f(void(*)(int*),int)"             => "f(void (*)(int *), int)",
        "f(int (*)[4], const float(&)[3])" => "f(int (*)[4], const float (&)[3])",
        "f(const char *const *)"           => "f(const char *const *)",
      }.each do |source, normalized|
        Bindgen::TypeDatabase::MethodPattern.normalize(source).should eq(normalized)
      end
    end
  end

  describe "#matches?" do
    it "matches every overload by name" do
      pattern = Bindgen::TypeDatabase::MethodPattern.new("f")
      pattern.matches?(build_method("f", [int])).should be_true
      pattern.matches?(build_method("f", [int, ptr])).should be_true
      pattern.matches?(build_method("g", [int])).should be_false
    end

    it "matches the call operator by name or signature" do
      Bindgen::TypeDatabase::MethodPattern.new("operator()").matches?(build_method("operator()", [int])).should be_true
      Bindgen::TypeDatabase::MethodPattern.new("operator()").matches?(build_method("operator()", [] of Bindgen::Parser::Type)).should be_true
      pattern = Bindgen::TypeDatabase::MethodPattern.new("operator()(int)")
      pattern.matches?(build_method("operator()", [int])).should be_true
      pattern.matches?(build_method("operator()", [int, int])).should be_false
    end

    it "matches one overload by signature" do
      pattern = Bindgen::TypeDatabase::MethodPattern.new("f(int, const QString&)")
      pattern.matches?(build_method("f", [int, str_ref])).should be_true
      pattern.matches?(build_method("f", [int])).should be_false
      pattern.matches?(build_method("f", [int, str_ref], const: true)).should be_false
      Bindgen::TypeDatabase::MethodPattern.new("f(int, const QString&) const")
        .matches?(build_method("f", [int, str_ref], const: true)).should be_true
    end

    it "matches the signature by a regular expression" do
      pattern = Bindgen::TypeDatabase::MethodPattern.new("/^f\\(.*QString/")
      pattern.matches?(build_method("f", [int, str_ref])).should be_true
      pattern.matches?(build_method("f", [str_ref, int])).should be_true
      pattern.matches?(build_method("f", [int])).should be_false
    end
  end
end
