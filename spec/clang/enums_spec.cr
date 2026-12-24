require "./spec_helper"

describe "clang tool enums feature" do
  it "exports the underlying type" do
    clang_tool(
      <<-CPP,
        typedef unsigned short u16;
        enum Plain { A };
        enum Aliased : u16 { B };
        CPP
      "-e Plain -e Aliased",
      enums: {
        Plain:   {type: "unsigned int"},
        Aliased: {type: "unsigned short"},
      },
    )
  end

  it "exports unsigned values above the range of int64_t wrapped around" do
    clang_tool(
      <<-CPP,
        enum Wide : unsigned long long { Biggest = ~0ull, One = 1 };
        CPP
      "-e Wide",
      enums: {Wide: {values: {Biggest: -1, One: 1}}},
    )
  end
end
