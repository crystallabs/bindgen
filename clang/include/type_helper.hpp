#ifndef TYPE_HELPER_HPP
#define TYPE_HELPER_HPP

#include "structures.hpp"

namespace clang {
	class QualType;
	class ASTContext;
	class ParmVarDecl;
	class CXXRecordDecl;
	class Sema;
};

namespace TypeHelper {
	// Returns the fully qualified name of *qt*, without tag keywords.
	std::string fullyQualifiedName(const clang::QualType &qt, const clang::ASTContext &ctx);

	// Returns the type of the *record*.
	clang::QualType recordType(const clang::TagDecl *record);

	// Names the type *qt* *name*, regardless of how it's spelled.  Used for
	// class template instantiations, which are known by the name the user
	// configured instead of the one Clang prints.
	void registerTypeName(const clang::QualType &qt, const std::string &name);

	// Forgets all names registered through `registerTypeName`.
	void clearTypeNames();

	// Returns the name registered for *qt*, if any.
	std::optional<std::string> registeredTypeName(const clang::QualType &qt);

	// Returns the qualified name of *record*, or its registered name.
	std::string recordName(const clang::CXXRecordDecl *record);

	Type qualTypeToType(const clang::QualType &qt, clang::ASTContext &ctx);

	void qualTypeToType(Type &target, const clang::QualType &qt, clang::ASTContext &ctx);

	bool readValue(LiteralData &literal, const clang::QualType &qt,
	  clang::ASTContext &ctx, const clang::Expr *expr);

	bool valueFromApValue(LiteralData &value, const clang::APValue &apValue, const clang::QualType &qt);

	Argument processFunctionParameter(const clang::ParmVarDecl *decl);

	// Looks through the private and protected typedefs in *qt*, which C++ code
	// outside of their class can't name.
	clang::QualType accessibleType(clang::QualType qt, const clang::ASTContext &ctx);

	// Returns the declaration of *func* which tells the most about it: The names
	// and defaults of the arguments may be missing in others, like in `friend`s.
	const clang::FunctionDecl *mainDeclaration(const clang::FunctionDecl *func);

	void addFunctionParameters(const clang::FunctionDecl *func, Method &m);

	// Returns the documentation comment of *decl*, without the comment
	// markers.  Returns the one of the template pattern for a declaration
	// instantiated from a template.  Empty if there's none.
	std::string docComment(const clang::Decl *decl);

	// The semantic analysis of the parsed code, for `isCallable`.
	void setSema(clang::Sema *sema);

	// Can the generated code call *func*?  Not if it's deleted, `consteval` or
	// unavailable, or its `requires` clause isn't satisfied, like that of a
	// method in an instantiation of its class template.
	bool isCallable(const clang::FunctionDecl *func);
};

#endif // RECORD_MATCH_HANDLER_HPP
