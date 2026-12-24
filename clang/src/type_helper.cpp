#include "type_helper.hpp"

#include "clang/AST/QualTypeNames.h"
#include "clang/Basic/Version.h"
#include "clang/Sema/Sema.h"
#include "clang/AST/Type.h"
#include "clang/AST/Decl.h"
#include "clang/AST/DeclTemplate.h"
#include "clang/AST/ExprCXX.h"
#include "clang/AST/RawCommentList.h"
#include "llvm/ADT/StringExtras.h"
#include "llvm/Support/JSON.h"

#include <map>

static std::optional<Template> handleTemplate(const clang::TemplateSpecializationType *tmpl, clang::ASTContext &ctx);
static std::optional<Type> handleValueArgument(const clang::TemplateArgument &argument, clang::ASTContext &ctx);
static bool tryReadStringConstructor(LiteralData &literal, const clang::CXXConstructExpr *expr);
static Prototype functionPrototype(const clang::FunctionProtoType *proto, clang::ASTContext &ctx);

// Names of the types registered through `TypeHelper::registerTypeName`, by
// their canonical type.
static std::map<const clang::Type *, std::string> registeredNames;

static const clang::Type *canonicalTypePtr(const clang::QualType &qt) {
	return qt.getCanonicalType().getUnqualifiedType().getTypePtr();
}

void TypeHelper::registerTypeName(const clang::QualType &qt, const std::string &name) {
	registeredNames[canonicalTypePtr(qt)] = name;
}

void TypeHelper::clearTypeNames() {
	registeredNames.clear();
}

std::optional<std::string> TypeHelper::registeredTypeName(const clang::QualType &qt) {
	auto it = registeredNames.find(canonicalTypePtr(qt));
	if (it == registeredNames.end()) return std::nullopt;
	return it->second;
}

clang::QualType TypeHelper::recordType(const clang::TagDecl *record) {
#if CLANG_VERSION_MAJOR >= 22
	return record->getASTContext().getCanonicalTagType(record);
#else
	return record->getASTContext().getTagDeclType(record);
#endif
}

std::string TypeHelper::recordName(const clang::CXXRecordDecl *record) {
	if (auto name = registeredTypeName(recordType(record))) {
		return *name;
	}

	return record->getQualifiedNameAsString();
}

static bool isIdentifierChar(char c) {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_';
}

// Removes tag keywords like `struct` from the type *name*.  Clang keeps those
// if they were written in the source, regardless of the printing policy.
//
// This is done on the printed name on purpose:  Dropping the keyword from the
// type itself means rebuilding it, with different code for Clang up to 16
// (`ElaboratedType`), 17 to 21 (`PrintingPolicy::SuppressElaboration`) and 22
// (keyword stored in `TagType`).  A tag keyword can't appear in a type name
// in any other role, so the textual removal is exact.
static void removeTagKeywords(std::string &name) {
	for (const std::string keyword : { "struct ", "class ", "union ", "enum " }) {
		size_t pos = 0;

		while ((pos = name.find(keyword, pos)) != std::string::npos) {
			if (pos == 0 || !isIdentifierChar(name[pos - 1])) {
				name.erase(pos, keyword.size());
			} else {
				pos += keyword.size();
			}
		}
	}
}

// Rebuilds *qt*, if it's a pointer or reference, with what it points to replaced
// by the result of *map*.
template <typename F>
static clang::QualType mapPointee(clang::QualType qt, const clang::ASTContext &ctx, F map) {
	const clang::Type *ptr = qt.getTypePtr();

	if (const auto *pointer = llvm::dyn_cast<clang::PointerType>(ptr))
		return ctx.getQualifiedType(ctx.getPointerType(map(pointer->getPointeeType())), qt.getLocalQualifiers());
	if (const auto *ref = llvm::dyn_cast<clang::LValueReferenceType>(ptr))
		return ctx.getLValueReferenceType(map(ref->getPointeeTypeAsWritten()), ref->isSpelledAsLValue());

	return qt;
}

// Rebuilds *qt*, the template specialization *tmpl*, with its type arguments
// replaced by the results of *map*, and the others by their values, `1000` for
// `1000LL`, if *evaluate* is set.
template <typename F>
static clang::QualType mapTemplateArguments(clang::QualType qt, const clang::TemplateSpecializationType *tmpl, const clang::ASTContext &ctx, F map, bool evaluate = false) {
	bool changed = false;
	llvm::SmallVector<clang::TemplateArgument, 4> arguments;
	for (const clang::TemplateArgument &argument : tmpl->template_arguments()) {
		if (argument.getKind() == clang::TemplateArgument::Type) {
			clang::QualType type = map(argument.getAsType());
			changed = changed || type != argument.getAsType();
			arguments.push_back(clang::TemplateArgument(type));
		} else if (evaluate && argument.getKind() == clang::TemplateArgument::Expression &&
		           argument.getAsExpr()->isIntegerConstantExpr(ctx)) {
			const clang::Expr *expr = argument.getAsExpr();
			auto &mutableCtx = const_cast<clang::ASTContext &>(ctx); // Taken by Clang before 18
			arguments.push_back(clang::TemplateArgument(mutableCtx, expr->EvaluateKnownConstInt(ctx), expr->getType()));
			changed = true;
		} else {
			arguments.push_back(argument);
		}
	}
	if (!changed) return qt;

#if CLANG_VERSION_MAJOR >= 22
	clang::QualType rebuilt = ctx.getTemplateSpecializationType(tmpl->getKeyword(), tmpl->getTemplateName(), arguments, {});
#else
	clang::QualType rebuilt = ctx.getTemplateSpecializationType(tmpl->getTemplateName(), arguments, {});
#endif
	return ctx.getQualifiedType(rebuilt, qt.getLocalQualifiers());
}

// Qualifies the types in the function types *qt* contains, like `Item` in
// `std::function<void (Item *)>`: `clang::TypeName` leaves those as written.
static clang::QualType qualifyFunctions(clang::QualType qt, const clang::ASTContext &ctx) {
	auto recurse = [&](clang::QualType type) { return qualifyFunctions(type, ctx); };
	const clang::Type *ptr = qt.getTypePtr();

	if (const auto *function = llvm::dyn_cast<clang::FunctionProtoType>(ptr)) {
		auto qualify = [&](clang::QualType type) { return clang::TypeName::getFullyQualifiedType(recurse(type), ctx); };
		llvm::SmallVector<clang::QualType, 4> params;
		for (clang::QualType param : function->param_types()) params.push_back(qualify(param));
		return ctx.getFunctionType(qualify(function->getReturnType()), params, function->getExtProtoInfo());
	}

	if (const auto *paren = llvm::dyn_cast<clang::ParenType>(ptr))
		return ctx.getQualifiedType(ctx.getParenType(recurse(paren->getInnerType())), qt.getLocalQualifiers());

#if CLANG_VERSION_MAJOR < 22
	if (const auto *elab = llvm::dyn_cast<clang::ElaboratedType>(ptr)) {
		clang::QualType named = recurse(elab->getNamedType());
		return named == elab->getNamedType() ? qt : ctx.getQualifiedType(named, qt.getLocalQualifiers());
	}
#endif

	const auto *tmpl = llvm::dyn_cast<clang::TemplateSpecializationType>(ptr);
	if (!tmpl || tmpl->isTypeAlias()) return mapPointee(qt, ctx, recurse);

	return mapTemplateArguments(qt, tmpl, ctx, recurse);
}

// Spells out the typedefs of pointers which are `const` in *qt*: `const HandleP`
// is a `Handle *const`, which bindgen tells from a `const Handle *` by name.
static clang::QualType spellConstPointers(clang::QualType qt, const clang::ASTContext &ctx) {
	if (qt.isLocalConstQualified() && qt->isTypedefNameType() && qt->isPointerType()) {
		clang::QualType pointer = qt;
		while (pointer->isTypedefNameType()) pointer = pointer.getSingleStepDesugaredType(ctx);
		return ctx.getQualifiedType(spellConstPointers(pointer.getUnqualifiedType(), ctx), qt.getQualifiers());
	}

	return mapPointee(qt, ctx, [&](clang::QualType type) { return spellConstPointers(type, ctx); });
}

clang::QualType TypeHelper::accessibleType(clang::QualType qt, const clang::ASTContext &ctx) {
	if (const auto *typedefType = qt->getAs<clang::TypedefType>()) {
		clang::AccessSpecifier access = typedefType->getDecl()->getAccess();
		if (access != clang::AS_private && access != clang::AS_protected) return qt;

		return accessibleType(ctx.getQualifiedType(typedefType->desugar(), qt.getQualifiers()), ctx);
	}

	return mapPointee(qt, ctx, [&](clang::QualType type) { return accessibleType(type, ctx); });
}

std::string TypeHelper::fullyQualifiedName(const clang::QualType &qt, const clang::ASTContext &ctx) {
	clang::PrintingPolicy policy(ctx.getPrintingPolicy());
	policy.SuppressTagKeyword = true; // No `struct`, `class`, ... prefix.

	clang::QualType spelled = qualifyFunctions(spellConstPointers(qt, ctx), ctx);
	std::string name = clang::TypeName::getFullyQualifiedName(spelled, ctx, policy);
	removeTagKeywords(name);
	return name;
}

Type TypeHelper::qualTypeToType(const clang::QualType &qt, clang::ASTContext &ctx) {
	Type type;
	qualTypeToType(type, qt, ctx);
	return type;
}

// Looks through sugar without a name C++ code elsewhere can use: `auto`,
// `decltype(m_value)`, `__underlying_type(E)`, or the `__size_t` of `sizeof`.
static clang::QualType desugarUnnameable(clang::QualType qt, clang::ASTContext &ctx) {
	while (true) {
		const clang::Type *ptr = qt.getTypePtr();
		bool unnameable = llvm::isa<clang::AutoType, clang::DecltypeType, clang::TypeOfExprType, clang::TypeOfType, clang::UnaryTransformType>(ptr);
#if CLANG_VERSION_MAJOR >= 22
		unnameable = unnameable || llvm::isa<clang::PredefinedSugarType>(ptr);
#endif
		if (!unnameable) return mapPointee(qt, ctx, [&](clang::QualType type) { return desugarUnnameable(type, ctx); });

		clang::QualType step = ctx.getQualifiedType(qt->getLocallyUnqualifiedSingleStepDesugaredType(), qt.getLocalQualifiers());
		if (step == qt) return qt; // Not deduced
		qt = step;
	}
}

// Looks through the typedefs a class template instantiation declares, like
// `QList<QString>::value_type`: Their names are not useful to the binding, but
// the types they refer to are.  Other typedefs are kept, as type rules may
// name them.
static clang::QualType desugarInstantiationTypedefs(clang::QualType qt, clang::ASTContext &ctx) {
	while (const auto *typedefType = qt->getAs<clang::TypedefType>()) {
		const clang::DeclContext *context = typedefType->getDecl()->getDeclContext();
		if (!llvm::isa<clang::ClassTemplateSpecializationDecl>(context)) break;

		qt = ctx.getQualifiedType(typedefType->desugar(), qt.getLocalQualifiers());
	}

	return qt;
}

// Puts the template arguments written in the *alias* specialization back into
// its aliased type *qt*: Clang before 20 substitutes the canonical arguments,
// which turns the `std::string` of `couple<std::string, int>` into
// `std::basic_string<char, ...>`, a name the type rules don't know.  Only an
// argument naming the same type as the substituted one replaces it.
static clang::QualType resugarAliasArguments(clang::QualType qt, const clang::TemplateSpecializationType *alias, clang::ASTContext &ctx) {
	const clang::Type *ptr = qt.getTypePtr();
	clang::Qualifiers quals = qt.getLocalQualifiers();

	if (const auto *subst = llvm::dyn_cast<clang::SubstTemplateTypeParmType>(ptr)) {
#if CLANG_VERSION_MAJOR >= 16
		if (subst->getPackIndex()) return qt;
		const clang::TemplateTypeParmDecl *param = subst->getReplacedParameter();
		if (!param) return qt;
		unsigned depth = param->getDepth();
		unsigned index = subst->getIndex();
#else
		unsigned depth = subst->getReplacedParameter()->getDepth();
		unsigned index = subst->getReplacedParameter()->getIndex();
#endif

		const clang::TemplateDecl *aliasDecl = alias->getTemplateName().getAsTemplateDecl();
		if (!aliasDecl || aliasDecl->getTemplateParameters()->getDepth() != depth) return qt;

		auto written = alias->template_arguments();
		if (index >= written.size() || written[index].getKind() != clang::TemplateArgument::Type) return qt;

		clang::QualType writtenType = written[index].getAsType();
		if (!ctx.hasSameUnqualifiedType(writtenType, subst->getReplacementType())) return qt;

		return ctx.getQualifiedType(writtenType, quals);
	}

#if CLANG_VERSION_MAJOR < 22
	if (const auto *elab = llvm::dyn_cast<clang::ElaboratedType>(ptr)) {
		clang::QualType named = resugarAliasArguments(elab->getNamedType(), alias, ctx);
		if (named == elab->getNamedType()) return qt;
		return ctx.getQualifiedType(ctx.getElaboratedType(elab->getKeyword(), elab->getQualifier(), named, elab->getOwnedTagDecl()), quals);
	}
#endif

	if (const auto *pointer = llvm::dyn_cast<clang::PointerType>(ptr)) {
		clang::QualType pointee = resugarAliasArguments(pointer->getPointeeType(), alias, ctx);
		if (pointee == pointer->getPointeeType()) return qt;
		return ctx.getQualifiedType(ctx.getPointerType(pointee), quals);
	}

	if (const auto *ref = llvm::dyn_cast<clang::LValueReferenceType>(ptr)) {
		clang::QualType pointee = resugarAliasArguments(ref->getPointeeTypeAsWritten(), alias, ctx);
		if (pointee == ref->getPointeeTypeAsWritten()) return qt;
		return ctx.getQualifiedType(ctx.getLValueReferenceType(pointee, ref->isSpelledAsLValue()), quals);
	}

	if (const auto *ref = llvm::dyn_cast<clang::RValueReferenceType>(ptr)) {
		clang::QualType pointee = resugarAliasArguments(ref->getPointeeTypeAsWritten(), alias, ctx);
		if (pointee == ref->getPointeeTypeAsWritten()) return qt;
		return ctx.getQualifiedType(ctx.getRValueReferenceType(pointee), quals);
	}

	const auto *tmpl = llvm::dyn_cast<clang::TemplateSpecializationType>(ptr);
	if (!tmpl || tmpl->isTypeAlias()) return qt;

	return mapTemplateArguments(qt, tmpl, ctx, [&](clang::QualType type) { return resugarAliasArguments(type, alias, ctx); });
}

// Looks through alias template specializations, like Qt's `QPair<T1, T2>`
// for `std::pair<T1, T2>`: The alias is sugar over the type it names, which
// the type rules and the containers are keyed by.  A typedef of such a
// specialization is kept, as it may have rules of its own.
static clang::QualType desugarAliasTemplates(clang::QualType qt, clang::ASTContext &ctx) {
	while (true) {
		const clang::Type *ptr = qt.getTypePtr();
#if CLANG_VERSION_MAJOR < 22
		if (const auto *elab = llvm::dyn_cast<clang::ElaboratedType>(ptr)) {
			ptr = elab->getNamedType().getTypePtr();
		}
#endif

		const auto *tmpl = llvm::dyn_cast<clang::TemplateSpecializationType>(ptr);
		if (!tmpl || !tmpl->isTypeAlias()) break;

		qt = ctx.getQualifiedType(resugarAliasArguments(tmpl->getAliasedType(), tmpl, ctx), qt.getLocalQualifiers());
	}

	return qt;
}

// Looks through the typedefs in *qt*, also those in template arguments:
// `QVector<QPair<double, QVariant>>` for `QVariantAnimation::KeyValues`.  Unlike
// the canonical type, a `std::vector<int>` has no allocator as argument then.
static clang::QualType desugarTypedefs(clang::QualType qt, clang::ASTContext &ctx) {
	while (true) {
		qt = desugarUnnameable(desugarAliasTemplates(qt, ctx), ctx);
		const auto *typedefType = qt->getAs<clang::TypedefType>();
		if (!typedefType || !qt->isTypedefNameType()) break;

		qt = ctx.getQualifiedType(typedefType->desugar(), qt.getQualifiers());
	}

	auto recurse = [&](clang::QualType type) { return desugarTypedefs(type, ctx); };
	const clang::Type *ptr = qt.getTypePtr();
#if CLANG_VERSION_MAJOR < 22
	if (const auto *elab = llvm::dyn_cast<clang::ElaboratedType>(ptr)) ptr = elab->getNamedType().getTypePtr();
#endif

	if (const auto *tmpl = llvm::dyn_cast<clang::TemplateSpecializationType>(ptr)) {
		return mapTemplateArguments(qt, tmpl, ctx, recurse, true);
	}

	return mapPointee(qt, ctx, recurse);
}

// The type `std::string`, or a null type if the code doesn't include it.
static clang::QualType standardString(clang::ASTContext &ctx) {
	static const clang::ASTContext *known = nullptr;
	static clang::QualType string;
	if (known == &ctx) return string;

	known = &ctx;
	string = clang::QualType();
	for (const clang::NamedDecl *ns : ctx.getTranslationUnitDecl()->lookup(&ctx.Idents.get("std"))) {
		const auto *context = llvm::dyn_cast<clang::NamespaceDecl>(ns);
		if (!context) continue;

		for (const clang::NamedDecl *decl : context->lookup(&ctx.Idents.get("string"))) {
			if (const auto *typedefDecl = llvm::dyn_cast<clang::TypedefNameDecl>(decl)) {
				string = ctx.getTypeDeclType(typedefDecl);
			}
		}
	}

	return string;
}

// Replaces the class `std::string` names by the typedef, which the type rules
// know, in *qt*: the members of a `Stack<std::string>` have the class.
static clang::QualType nameStrings(clang::QualType qt, clang::ASTContext &ctx) {
	if (qt->isTypedefNameType()) return qt;

	auto recurse = [&](clang::QualType type) { return nameStrings(type, ctx); };
	const clang::Type *ptr = qt.getTypePtr();
	while (const auto *subst = llvm::dyn_cast<clang::SubstTemplateTypeParmType>(ptr)) {
		ptr = subst->getReplacementType().getTypePtr();
	}

	if (ptr->isRecordType()) {
		clang::QualType string = standardString(ctx);
		if (!string.isNull() && ctx.hasSameUnqualifiedType(qt, string)) {
			return ctx.getQualifiedType(string, qt.getQualifiers());
		}
	}

#if CLANG_VERSION_MAJOR < 22
	if (const auto *elab = llvm::dyn_cast<clang::ElaboratedType>(ptr)) ptr = elab->getNamedType().getTypePtr();
#endif

	if (const auto *tmpl = llvm::dyn_cast<clang::TemplateSpecializationType>(ptr)) {
		return mapTemplateArguments(qt, tmpl, ctx, recurse);
	}

	return mapPointee(qt, ctx, recurse);
}

void TypeHelper::qualTypeToType(Type &target, const clang::QualType &given, clang::ASTContext &ctx) {
	clang::QualType qt = given;
	while (true) {
		clang::QualType step = desugarUnnameable(desugarAliasTemplates(desugarInstantiationTypedefs(qt, ctx), ctx), ctx);
		if (step == qt) break;
		qt = step;
	}
	qt = nameStrings(qt, ctx);

#if CLANG_VERSION_MAJOR >= 22
	clang::QualType ut = qt; // `ElaboratedType` is gone.
#else
	const auto *elab = llvm::dyn_cast<clang::ElaboratedType>(qt.getTypePtr());
	clang::QualType ut = elab ? elab->getNamedType() : qt;
#endif

	if (target.fullName.empty()) {
		target.fullName = fullyQualifiedName(qt, ctx);
	}

	if (const auto *arr = ctx.getAsArrayType(qt)) {
		// The pointers and references reached before the outermost array, like
		// in `int (*)[4]`, apply to the whole array.  Those reached between two
		// arrays, like in `int (*[2])[4]`, can't be described by the extents.
		// Keep the inner array as base type then, which isn't known.
		int extents = static_cast<int>(target.extents.size());

		if (extents == 0) {
			target.arrayPointer = target.pointer;
		} else if (target.pointer > target.arrayPointer + extents) {
			target.baseName = fullyQualifiedName(qt.getUnqualifiedType(), ctx);
			return;
		}

		// Do not support `T [static 4]` or `T [*]` for now
#if CLANG_VERSION_MAJOR >= 18
		if (arr->getSizeModifier() == clang::ArraySizeModifier::Normal) {
#else
		if (arr->getSizeModifier() == clang::ArrayType::ArraySizeModifier::Normal) {
#endif
			// DependentSizedArrayType may be in class templates; assume it doesn't exist
			// Do not support VariableArrayType for now
			if (const auto *carr = llvm::dyn_cast<clang::ConstantArrayType>(arr)) {
				target.pointer++;
				target.extents.push_back(carr->getSize().getZExtValue());
				return qualTypeToType(target, carr->getElementType(), ctx); // Recurse
			}
			else if (const auto *iarr = llvm::dyn_cast<clang::IncompleteArrayType>(arr)) {
				target.pointer++;
				target.extents.push_back(0);
				return qualTypeToType(target, iarr->getElementType(), ctx); // Recurse
			}
		}

		// Unsupported arrays become the base type.
		if (extents == 0) {
			target.arrayPointer = 0;
		}
	}

	if (qt->isReferenceType() || qt->isPointerType()) {
		target.isReference = target.isReference || qt->isReferenceType();
		target.isMove = target.isMove || qt->isRValueReferenceType();
		target.pointer++;
		return qualTypeToType(target, qt->getPointeeType(), ctx); // Recurse
	}

	// Not a reference or pointer.
	target.isConst = qt.isConstQualified();
	target.isVoid = qt->isVoidType();
	target.isBuiltin = qt->isBuiltinType();
	target.baseName = fullyQualifiedName(qt.getUnqualifiedType(), ctx);

	// Instantiations to be wrapped are known by their configured name.
	if (auto name = registeredTypeName(qt)) {
		target.baseName = *name;
	}

	// A typedef is reported with the type it names too, like `QList<QFileInfo>`
	// for `QFileInfoList`, so bindgen can look through it if it has no rules.
	if (qt->isTypedefNameType()) {
		// The typedefs on the way, like `std::chrono::nanoseconds` of
		// `QElapsedTimer::Duration`, may have rules of their own, so they are
		// reported too.
		target.desugared = fullyQualifiedName(nameStrings(desugarTypedefs(qt, ctx).getUnqualifiedType(), ctx), ctx);
		if (target.desugared == target.baseName) { // `std::string` itself
			target.desugared = fullyQualifiedName(qt.getCanonicalType().getUnqualifiedType(), ctx);
		}

		clang::QualType step = qt.getUnqualifiedType();
		while (step->isTypedefNameType()) {
			step = step.getSingleStepDesugaredType(ctx).getUnqualifiedType();
			if (!step->isTypedefNameType()) break;

			std::string name = fullyQualifiedName(step, ctx);
			if (name != target.baseName && (target.typedefs.empty() || target.typedefs.back() != name)) {
				target.typedefs.push_back(name);
			}
		}
	}

	if (const auto *tmpl = llvm::dyn_cast<clang::TemplateSpecializationType>(ut.getTypePtr())) {
		target.templ = handleTemplate(tmpl, ctx);
		if (target.templ) {
			target.templ->fullName = target.baseName;
		}
	}

	// A typedef of a `std::function`, like `QTextDocument::ResourceProvider`,
	// gets the template arguments of the function it names, so bindgen takes
	// it as one: the typedef itself names no template.
	if (!target.templ && qt->isTypedefNameType()) {
		if (const auto *record = qt.getCanonicalType()->getAsCXXRecordDecl()) {
			if (const auto *spec = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(record)) {
				std::string name = spec->getSpecializedTemplate()->getQualifiedNameAsString();
				if (name == "std::function") {
					Template t;
					t.baseName = name;
					t.fullName = target.baseName;
					for (const clang::TemplateArgument &argument : spec->getTemplateArgs().asArray()) {
						if (argument.getKind() == clang::TemplateArgument::Type) {
							t.arguments.push_back(qualTypeToType(argument.getAsType(), ctx));
						}
					}
					target.templ = t;
				}
			}
		}
	}

	// A function type, like the argument of `std::function<int (int)>` or the
	// pointee of a function pointer: its return and parameter types, in this
	// order, as the arguments of a template named like the function type, so
	// bindgen can build a `Proc` from it.
	if (const auto *function = qt->getAs<clang::FunctionProtoType>()) {
		target.prototype = std::make_shared<Prototype>(functionPrototype(function, ctx));

		Template t;
		t.baseName = target.baseName;
		t.fullName = target.baseName;
		t.arguments.push_back(target.prototype->returnType);
		t.arguments.insert(t.arguments.end(),
			target.prototype->arguments.begin(), target.prototype->arguments.end());

		target.isFunction = true;
		target.templ = t;
	}
}

// Describes the signature of the function type *proto*.  The parameter types
// are adjusted already, like an array parameter to a pointer.
static Prototype functionPrototype(const clang::FunctionProtoType *proto, clang::ASTContext &ctx) {
	Prototype p;
	p.returnType = TypeHelper::qualTypeToType(proto->getReturnType(), ctx);

	for (const clang::QualType &param : proto->getParamTypes()) {
		p.arguments.push_back(TypeHelper::qualTypeToType(param, ctx));
	}

	p.isVariadic = proto->isVariadic();
	p.isDefaultCallingConvention =
		proto->getCallConv() == ctx.getDefaultCallingConvention(proto->isVariadic(), false);
	return p;
}

static std::optional<Template> handleTemplate(const clang::TemplateSpecializationType *tmpl, clang::ASTContext &ctx) {
	Template t;

	if (!tmpl) return std::nullopt;

	if (const clang::TemplateDecl *decl = tmpl->getTemplateName().getAsTemplateDecl()) {
		t.baseName = decl->getQualifiedNameAsString();
	}

	for (const clang::TemplateArgument &argument : tmpl->template_arguments()) {
		if (argument.getKind() == clang::TemplateArgument::Type) {
			t.arguments.push_back(TypeHelper::qualTypeToType(argument.getAsType(), ctx));
		} else if (auto value = handleValueArgument(argument, ctx)) {
			t.arguments.push_back(*value);
		} else {
			return std::nullopt;
		}
	}

	return t;
}

// Describes the non-type template *argument* as type named after its value,
// like `4` in `std::array<int, 4>`.  Only integral values are supported.
static std::optional<Type> handleValueArgument(const clang::TemplateArgument &argument, clang::ASTContext &ctx) {
	llvm::APSInt value;
	clang::QualType qt;

	if (argument.getKind() == clang::TemplateArgument::Integral) {
		value = argument.getAsIntegral();
		qt = argument.getIntegralType();
	} else if (argument.getKind() == clang::TemplateArgument::Expression) {
		const clang::Expr *expr = argument.getAsExpr();
		clang::Expr::EvalResult result;

		if (expr->isValueDependent() || !expr->EvaluateAsInt(result, ctx))
			return std::nullopt;

		value = result.Val.getInt();
		qt = expr->getType();
	} else {
		return std::nullopt;
	}

	Type type;
	if (qt->isBooleanType()) {
		type.baseName = value.getBoolValue() ? "true" : "false";
	} else {
		type.baseName = llvm::toString(value, 10);
	}

	type.fullName = type.baseName;
	return type;
}

Argument TypeHelper::processFunctionParameter(const clang::ParmVarDecl *decl) {
	clang::ASTContext &ctx = decl->getASTContext();
	Argument arg;

	// The arguments of a private method aren't named by the binding.
	const auto *method = llvm::dyn_cast<clang::CXXMethodDecl>(decl->getDeclContext());
	bool isPrivate = method && method->getAccess() == clang::AS_private;

	clang::QualType qt = isPrivate ? decl->getType() : accessibleType(decl->getType(), ctx);
	qualTypeToType(arg, qt, ctx);
	arg.name = decl->getQualifiedNameAsString();
	arg.isVariadic = false;
	arg.hasDefault = decl->hasDefaultArg();
	arg.value.clear();

	// If the parameter has a default value, try to figure out this value.  Can
	// fail if e.g. the call has side-effects (Like calling another method).  Will
	// work for constant expressions though, like `true` or `3 + 5`.
	if (arg.hasDefault) {
		TypeHelper::readValue(arg.value, qt, ctx, decl->getDefaultArg());
	}

	return arg;
}

static bool isStringClass(const clang::CXXRecordDecl *record) {
	std::string name = record->getQualifiedNameAsString();
	// Newer Clang versions don't print the inline namespace.
	return name == "std::basic_string" || name == "std::__cxx11::basic_string" || name == "std::__1::basic_string";
}

static bool describesStringClass(const clang::CXXConstructorDecl *ctorDecl) {
	return isStringClass(ctorDecl->getParent());
}

// Is *qt* a string, so a literal is its value?  Another class may be
// constructed from one, like a `Path` from `"/tmp"`.
static bool isStringType(const clang::QualType &qt) {
	clang::QualType type = qt.getNonReferenceType();
	if (type->isPointerType()) return type->getPointeeType()->isCharType();

	const clang::CXXRecordDecl *record = type->getAsCXXRecordDecl();
	return record && isStringClass(record);
}

static bool stringLiteralFromExpression(LiteralData &literal, const clang::Expr *expr) {
	if (const clang::MaterializeTemporaryExpr *argExpr = llvm::dyn_cast<clang::MaterializeTemporaryExpr>(expr)) {
		return stringLiteralFromExpression(literal, argExpr->getSubExpr());
	} else if (const clang::ExprWithCleanups *cleanupExpr = llvm::dyn_cast<clang::ExprWithCleanups>(expr)) {
		return stringLiteralFromExpression(literal, cleanupExpr->getSubExpr());
	} else if (const clang::CXXBindTemporaryExpr *bindExpr = llvm::dyn_cast<clang::CXXBindTemporaryExpr>(expr)) {
		return stringLiteralFromExpression(literal, bindExpr->getSubExpr());
	} else if (const clang::CastExpr *castExpr = llvm::dyn_cast<clang::CastExpr>(expr)) {
		return stringLiteralFromExpression(literal, castExpr->getSubExprAsWritten());
	} else if (const clang::CXXConstructExpr *ctorExpr = llvm::dyn_cast<clang::CXXConstructExpr>(expr)) {
		return tryReadStringConstructor(literal, ctorExpr);
	} else if (const clang::ParenExpr *parenExpr = llvm::dyn_cast<clang::ParenExpr>(expr)) {
		return stringLiteralFromExpression(literal, parenExpr->getSubExpr());
	} else if (const clang::StringLiteral *strExpr = llvm::dyn_cast<clang::StringLiteral>(expr)) {
		if (strExpr->getCharByteWidth() != 1) return false; // `L"..."`

		// We found it!
		literal = strExpr->getString().str();
		return true;
	} else { // Failed to destructure.
		return false;
	}
}

static bool tryReadStringConstructor(LiteralData &literal, const clang::CXXConstructExpr *expr) {
	if (!describesStringClass(expr->getConstructor())) {
		return false;
	}

	// The constructor call needs to have no (= empty) or a single argument.
	if (expr->getNumArgs() == 0) { // This is an empty string!
		literal = std::string();
		return true;
	} else if (expr->getNumArgs() == 1) {
		return stringLiteralFromExpression(literal, expr->getArg(0));
	} else { // No rules for more than one argument.
		return false;
	}
}

bool TypeHelper::valueFromApValue(LiteralData &value, const clang::APValue &apValue, const clang::QualType &qt) {
	if (qt->isPointerType()) {
		// For a pointer-type, just store if it was `nullptr` (== true).
		if (!apValue.isLValue() || !apValue.isNullPointer()) return false;
		value = true;
	} else if (qt->isBooleanType()) {
		if (!apValue.isInt()) return false;
		value = apValue.getInt().getBoolValue();
	} else if (qt->isIntegerType()) {
		// An address cast to an integer is no `Int`, and `__int128` may not fit.
		if (!apValue.isInt()) return false;
		const llvm::APSInt &v = apValue.getInt();
		if (qt->isSignedIntegerType()) {
			if (!v.isSignedIntN(64)) return false;
			value = static_cast<int64_t>(v.getSExtValue());
		} else {
			if (!v.isIntN(64)) return false;
			value = static_cast<uint64_t>(v.getZExtValue());
		}
	} else if (qt->isFloatingType()) {
		if (!apValue.isFloat()) return false; // `_Complex`
		const llvm::APFloat &f = apValue.getFloat();
		if (&f.getSemantics() == &llvm::APFloat::IEEEsingle()) {
			value = static_cast<double>(f.convertToFloat());
		} else if (&f.getSemantics() == &llvm::APFloat::IEEEdouble()) {
			value = f.convertToDouble();
		} else {
			return false;
		}
	} else {
		return false;
	}

	return true;
}

bool TypeHelper::readValue(LiteralData &literal, const clang::QualType &qt,
	clang::ASTContext &ctx, const clang::Expr *expr) {
	clang::Expr::EvalResult result;

	if (!expr) return false; // Sanity check

	if (!expr->EvaluateAsRValue(result, ctx)) {
		// Failed to evaluate - Try to unpack this expression
		return isStringType(qt) && stringLiteralFromExpression(literal, expr);
	}

	if (result.HasSideEffects || result.HasUndefinedBehavior) {
		return false; // Don't accept if there are side-effects or undefined behaviour.
	}

	if (qt->isPointerType() && qt->getPointeeType()->isCharType() &&
			!(result.Val.isLValue() && result.Val.isNullPointer())) {
		return stringLiteralFromExpression(literal, expr);
	} else {
		return TypeHelper::valueFromApValue(literal, result.Val, qt);
	}
}

const clang::FunctionDecl *TypeHelper::mainDeclaration(const clang::FunctionDecl *func) {
	const clang::FunctionDecl *best = nullptr;
	unsigned bestScore = 0;

	for (const clang::FunctionDecl *decl : func->redecls()) {
		if (decl->getLexicalDeclContext()->isFunctionOrMethod()) continue;

		unsigned score = 1;
		for (const clang::ParmVarDecl *param : decl->parameters()) {
			if (param->hasDefaultArg()) score += 1000;
			if (param->getIdentifier()) score++;
		}

		// `redecls` starts anywhere, but the first one in the source shall win.
		if (score > bestScore || (score == bestScore && decl->isFirstDecl())) {
			best = decl;
			bestScore = score;
		}
	}

	return best ? best : func->getFirstDecl();
}

void TypeHelper::addFunctionParameters(const clang::FunctionDecl *func, Method &m) {
	// The `this Foo &self` of C++23 isn't passed by the caller.
#if CLANG_VERSION_MAJOR >= 18
	unsigned first = func->hasCXXExplicitFunctionObjectParameter() ? 1 : 0;
#else
	unsigned first = 0;
#endif

	for (unsigned i = first; i < func->getNumParams(); i++) {
		Argument arg = TypeHelper::processFunctionParameter(func->parameters()[i]);

		if (arg.hasDefault && m.firstDefaultArgument < 0)
			m.firstDefaultArgument = i - first;

		m.arguments.push_back(arg);
	}

	if (func->isVariadic()) { // Support vararg functions
		Argument arg;
		arg.name = "...";
		arg.isVariadic = true;
		arg.hasDefault = false;
		m.arguments.push_back(arg);
	}
}

// Returns the declaration *decl* was instantiated from, or *decl* itself.
// Clang doesn't attach comments to implicit template instantiations.
static const clang::Decl *templatePattern(const clang::Decl *decl) {
	if (auto *record = llvm::dyn_cast<clang::CXXRecordDecl>(decl)) {
		if (auto *pattern = record->getTemplateInstantiationPattern())
			return pattern;
	} else if (auto *func = llvm::dyn_cast<clang::FunctionDecl>(decl)) {
		if (auto *pattern = func->getTemplateInstantiationPattern())
			return pattern;
	} else if (auto *enumeration = llvm::dyn_cast<clang::EnumDecl>(decl)) {
		if (auto *pattern = enumeration->getTemplateInstantiationPattern())
			return pattern;
	} else if (auto *var = llvm::dyn_cast<clang::VarDecl>(decl)) {
		if (auto *pattern = var->getTemplateInstantiationPattern())
			return pattern;
	} else if (auto *field = llvm::dyn_cast<clang::FieldDecl>(decl)) {
		// Fields have no link to their pattern, find it by name.
		auto *record = llvm::dyn_cast<clang::CXXRecordDecl>(field->getParent());
		auto *pattern = record ? record->getTemplateInstantiationPattern() : nullptr;
		if (pattern && field->getIdentifier()) {
			for (auto *candidate : pattern->lookup(field->getDeclName())) {
				if (llvm::isa<clang::FieldDecl>(candidate))
					return candidate;
			}
		}
	}

	return decl;
}

static clang::Sema *currentSema = nullptr;

void TypeHelper::setSema(clang::Sema *sema) { currentSema = sema; }

bool TypeHelper::isCallable(const clang::FunctionDecl *func) {
	if (func->isDeleted() || func->isConsteval() || func->hasAttr<clang::UnavailableAttr>()) return false;
	if (!func->getTrailingRequiresClause() || func->isDependentContext() || !currentSema) return true;

	// `true` is returned for an error, which is reported already
	clang::ConstraintSatisfaction satisfaction;
	return !currentSema->CheckFunctionConstraints(func, satisfaction) && satisfaction.IsSatisfied;
}

std::string TypeHelper::docComment(const clang::Decl *decl) {
	decl = templatePattern(decl);
	clang::ASTContext &ctx = decl->getASTContext();
	const clang::RawComment *comment = ctx.getRawCommentForAnyRedecl(decl);
	if (!comment) return std::string();

	// Headers may be in another encoding, but the Crystal source must be UTF-8.
	return llvm::json::fixUTF8(comment->getFormattedText(ctx.getSourceManager(), ctx.getDiagnostics()));
}
