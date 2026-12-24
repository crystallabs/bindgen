#include "common.hpp"
#include "clang/AST/RecordLayout.h"
#include "record_match_handler.hpp"
#include "enum_match_handler.hpp"
#include "type_helper.hpp"

RecordMatchHandler::RecordMatchHandler(Document &doc, const std::string &name)
	: m_document(doc), m_className(name)
{
}

void RecordMatchHandler::run(const clang::ast_matchers::MatchFinder::MatchResult &result) {
	const clang::CXXRecordDecl *record = result.Nodes.getNodeAs<clang::CXXRecordDecl>("recordDecl");
	if (!record || this->m_instantiated) return;

	// The pattern of a class template has no layout, only its
	// instantiations do.  It may also be another type of the same name in
	// a different scope, so only remember it for `finish()`.  The same goes
	// for an instantiation in the headers: it isn't the one of that name.
	if (record->isDependentType() || llvm::isa<clang::ClassTemplateSpecializationDecl>(record)) {
		this->m_foundTemplate = true;
		return;
	}

	runOnDefinition(record);
}

void RecordMatchHandler::runOnDefinition(const clang::CXXRecordDecl *definition) {
	this->m_found = true;
	m_classesToRun.push_back(std::make_pair(definition, this->m_className));

	bool anonymous = false;
	while (!m_classesToRun.empty()) {
		const clang::CXXRecordDecl *record = m_classesToRun.back().first;
		std::string name = m_classesToRun.back().second;
		m_classesToRun.pop_back();

		Class klass;
		klass.name = name;
		klass.isAnonymous = anonymous;
		if (runOnRecord(klass, record)) {
			this->m_document.classes[name] = klass;
		}

		// every added record is anonymous except the first one
		anonymous = true;
	}
}

void RecordMatchHandler::runOnInstantiation(const clang::CXXRecordDecl *definition) {
	this->m_instantiated = true;
	runOnDefinition(definition);
}

void RecordMatchHandler::runOnDeclaration(const clang::CXXRecordDecl *record) {
	if (this->m_found) return;
	this->m_found = true;

	Class &klass = this->m_document.classes[this->m_className];
	klass.name = this->m_className;
	klass.typeKind = record->getTagKind();
	klass.isDestructible = false;
	klass.doc = TypeHelper::docComment(record);
}

bool RecordMatchHandler::isInstantiation(const std::string &className) {
	return className.find('<') != std::string::npos;
}

void RecordMatchHandler::finish() {
	if (this->m_found) return;

	if (this->m_foundTemplate) {
		this->m_document.errors.push_back(
			"'" + this->m_className + "' is a class template, which can't be wrapped as class."
			"  Wrap an instantiation like '" + this->m_className + "<int>' instead");
	} else if (isInstantiation(this->m_className)) {
		this->m_document.errors.push_back(
			"'" + this->m_className + "' doesn't name a complete class template instantiation");
	}
}

// Is a function of *type* declared to throw nothing?
static bool isNoexcept(const clang::FunctionProtoType *type) {
	// The specifier of a template instance's method is instantiated on use.
	if (type->getExceptionSpecType() == clang::EST_Uninstantiated)
		type = type->getExceptionSpecTemplate()->getType()->getAs<clang::FunctionProtoType>();

	return !clang::isUnresolvedExceptionSpec(type->getExceptionSpecType()) && type->isNothrow();
}

// The specifiers an override of the virtual *method* has to repeat, besides
// `const`.
static std::string overrideSpecifiers(const clang::CXXMethodDecl *method) {
	llvm::SmallVector<llvm::StringRef, 3> specifiers;
	if (method->isVolatile()) specifiers.push_back("volatile");
	if (method->getRefQualifier() == clang::RQ_LValue) specifiers.push_back("&");
	if (isNoexcept(method->getType()->castAs<clang::FunctionProtoType>())) specifiers.push_back("noexcept");

	return llvm::join(specifiers, " ");
}

// Is *method* called on an object which is `const`, or on an rvalue only?  The
// object may be an explicit parameter, like `this const Foo &self`.
static bool isConstMethod(const clang::CXXMethodDecl *method) {
#if CLANG_VERSION_MAJOR >= 18
	if (method->isExplicitObjectMemberFunction()) {
		clang::QualType self = method->getParamDecl(0)->getType();
		return !self->isReferenceType() || self->getPointeeType().isConstQualified();
	}
#endif
	return method->isConst();
}

static bool isRvalueMethod(const clang::CXXMethodDecl *method) {
#if CLANG_VERSION_MAJOR >= 18
	if (method->isExplicitObjectMemberFunction())
		return method->getParamDecl(0)->getType()->isRValueReferenceType();
#endif
	return method->getRefQualifier() == clang::RQ_RValue;
}

// Is *method* a copy constructor or `operator=` written by the compiler?
static bool isDefaultedCopy(const clang::CXXMethodDecl *method) {
	if (method->isUserProvided()) return false;

	auto *ctor = llvm::dyn_cast<clang::CXXConstructorDecl>(method);
	return ctor ? ctor->isCopyConstructor() : method->isCopyAssignmentOperator();
}

bool RecordMatchHandler::runOnMethod(Method &m, Class &klass, const clang::CXXMethodDecl *method, bool isSignal) {
	// For a destructor, only store if this type can be destructed.
	if (llvm::isa<clang::CXXDestructorDecl>(method)) {
		// There may be more than one in C++20, chosen by their `requires` clauses
		const clang::CXXDestructorDecl *used = method->getParent()->getDestructor();
		if (used && used->getCanonicalDecl() != method->getCanonicalDecl()) return false;

		klass.isDestructible = !method->isDeleted() && method->getAccess() != clang::AS_private;
		return false;
	}

	// An rvalue-qualified method can't be called on a wrapped object.
	if (!TypeHelper::isCallable(method) || isRvalueMethod(method)) return false;

	m.className = TypeHelper::recordName(method->getParent());
	m.isConst = isConstMethod(method);
	m.isVirtual = method->isVirtual();
#if CLANG_VERSION_MAJOR >= 18
	m.isPure = method->isPureVirtual();
#else
	m.isPure = method->isPure();
#endif
	m.isFinal = method->hasAttr<clang::FinalAttr>();
	if (m.isVirtual) m.overrideSpecifiers = overrideSpecifiers(method);
	m.isExternC = method->isExternC();
	m.isDeprecated = method->hasAttr<clang::DeprecatedAttr>();
	m.access = method->getAccess();
	m.isBuiltin = !method->isUserProvided();
	m.doc = TypeHelper::docComment(method);

	clang::ASTContext &ctx = method->getASTContext();
	const clang::CXXConstructorDecl* ctor = llvm::dyn_cast<clang::CXXConstructorDecl>(method);

	// Figure out what we have found
	if (ctor) {
		if (ctor->isMoveConstructor()) {
			return false; // Move constructors aren't really wrappable
		}

		m.type = ctor->isCopyConstructor() ? Method::CopyConstructor : Method::Constructor;
	} else { // Normal method
		m.type = method->isStatic() ? Method::StaticMethod : Method::MemberMethod;
		m.name = method->getNameAsString();
		m.returnType = TypeHelper::qualTypeToType(TypeHelper::accessibleType(method->getReturnType(), ctx), ctx);

		if (method->getOverloadedOperator() != clang::OO_None) {
			m.type = Method::Operator;
		} else if (auto conv = llvm::dyn_cast<clang::CXXConversionDecl>(method)) {
			m.type = Method::ConversionOperator; // TODO: Add conversion method support.
		} else if (isSignal && m.type == Method::MemberMethod && method->isUserProvided()) {
			m.type = Method::Signal;
		}
	}

	TypeHelper::addFunctionParameters(method, m);
	return true;
}

// Has *record*, which isn't packed itself, a member which is, and which is at
// another offset, or makes the record smaller, thereby?
static bool hasPackedMember(const clang::CXXRecordDecl *record) {
	if (record->isDependentType() || record->isInvalidDecl()) return false;

	clang::ASTContext &ctx = record->getASTContext();
	for (const clang::FieldDecl *field : record->fields()) {
		if (!field->hasAttr<clang::PackedAttr>() || field->isBitField()) continue;

		const clang::ASTRecordLayout &layout = ctx.getASTRecordLayout(record);
		uint64_t align = ctx.getTypeAlign(field->getType());
		if (layout.getFieldOffset(field->getFieldIndex()) % align != 0 || ctx.toBits(layout.getSize()) % align != 0)
			return true;
	}

	return false;
}

// Returns the alignment limit in bytes the packing of *record* sets, if it
// moves any of its members: 1 for `__attribute__((packed))`, also of a member
// itself, or N for `#pragma pack(N)`.  Returns 0 if the record isn't packed, or the packing
// doesn't change its layout.
static int packAlignment(const clang::CXXRecordDecl *record) {
	clang::ASTContext &ctx = record->getASTContext();
	int64_t limit;

	if (record->hasAttr<clang::PackedAttr>()) {
		limit = 1;
	} else if (auto *pack = record->getAttr<clang::MaxFieldAlignmentAttr>()) {
		limit = pack->getAlignment() / ctx.getCharWidth();
	} else {
		return hasPackedMember(record) ? 1 : 0;
	}

	for (const clang::FieldDecl *field : record->fields()) {
		if (ctx.getTypeAlignInChars(field->getType()).getQuantity() > limit)
			return limit;
	}

	return 0;
}

// Can an instance of *record* be assigned to another one?  Told from the
// declarations, as `std::is_copy_assignable` makes clang declare the implicit
// `operator=` of the class, which would be wrapped then.
static bool isCopyAssignable(const clang::CXXRecordDecl *record, bool isBase = false) {
	record = record->getDefinition();
	if (!record || record->isDependentType() || record->isInvalidDecl()) return true;

	bool declared = false;
	for (const clang::CXXMethodDecl *method : record->methods()) {
		if (!method->isCopyAssignmentOperator()) continue;
		declared = true;
		if (method->isDeleted()) continue;
		if (method->getAccess() == clang::AS_public) return true;
		if (isBase && method->getAccess() == clang::AS_protected) return true;
	}

	if (declared) return false;

	// The implicit `operator=` is deleted in these cases.
	if (record->hasUserDeclaredMoveConstructor() || record->hasUserDeclaredMoveAssignment()) return false;

	for (const clang::CXXBaseSpecifier &base : record->bases()) {
		const clang::CXXRecordDecl *baseRecord = base.getType()->getAsCXXRecordDecl();
		if (baseRecord && !isCopyAssignable(baseRecord, true)) return false;
	}

	for (const clang::FieldDecl *field : record->fields()) {
		if (field->getType()->isReferenceType()) return false;

		clang::QualType type = record->getASTContext().getBaseElementType(field->getType());
		if (type.isConstQualified()) return false;

		const clang::CXXRecordDecl *fieldRecord = type->getAsCXXRecordDecl();
		if (!fieldRecord) continue;
		if (!isCopyAssignable(fieldRecord)) return false;
		if (record->isUnion() && !fieldRecord->hasTrivialCopyAssignment()) return false;
	}

	return true;
}

// Finds the classes which declare a copy constructor and an `operator=` that
// don't compile: those with a container of the standard library whose elements
// can't be copied, like a `std::vector<std::unique_ptr<T>>`, as a member at any
// depth.  C++ notices only when they are used, `std::is_copy_constructible` is
// true for such a class.
class UncopyableElements {
public:
	// Do the copy constructor and the `operator=` of *record* fail to compile?
	bool in(const clang::CXXRecordDecl *record) {
		record = record->getDefinition();
		if (!record || record->isDependentType() || record->isInvalidDecl()) return false;

		// A class can contain a container of itself.
		if (!m_visited.insert(record).second) return false;

		clang::QualType element = memberType(record, "value_type");
		if (!element.isNull() && !memberType(record, "allocator_type").isNull()) {
			const clang::CXXRecordDecl *elementRecord = element->getAsCXXRecordDecl();
			return elementRecord && !isCopyConstructible(elementRecord);
		}

		// The adaptors, like `std::queue`, copy the container they are made of.
		clang::QualType container = memberType(record, "container_type");
		if (!element.isNull() && !container.isNull())
			return container->getAsCXXRecordDecl() && in(container->getAsCXXRecordDecl());

		if (hasUserProvidedCopy(record)) return false;

		for (const clang::CXXBaseSpecifier &base : record->bases()) {
			const clang::CXXRecordDecl *baseRecord = base.getType()->getAsCXXRecordDecl();
			if (baseRecord && in(baseRecord)) return true;
		}

		for (const clang::FieldDecl *field : record->fields()) {
			clang::QualType type = record->getASTContext().getBaseElementType(field->getType());
			const clang::CXXRecordDecl *fieldRecord = type->getAsCXXRecordDecl();
			if (fieldRecord && in(fieldRecord)) return true;
		}

		return false;
	}

private:
	// The type named by the `typedef` *name* of *record*, if there's one.
	static clang::QualType memberType(const clang::CXXRecordDecl *record, llvm::StringRef name) {
		clang::DeclarationName id(&record->getASTContext().Idents.get(name));
		for (const clang::NamedDecl *decl : record->lookup(id)) {
			if (auto *type = llvm::dyn_cast<clang::TypedefNameDecl>(decl)) return type->getUnderlyingType();
		}

		return clang::QualType();
	}

	static bool hasUserProvidedCopy(const clang::CXXRecordDecl *record) {
		for (const clang::CXXConstructorDecl *ctor : record->ctors()) {
			if (ctor->isCopyConstructor() && ctor->isUserProvided()) return true;
		}

		return false;
	}

	// Is *record* the instance of a class template which can only be moved?
	static bool isMoveOnlyTemplate(const clang::CXXRecordDecl *record) {
		auto *instance = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(record);
		if (!instance) return false;

		const clang::CXXRecordDecl *pattern = instance->getSpecializedTemplate()->getTemplatedDecl()->getDefinition();
		if (!pattern) return false;

		bool declared = false;
		for (const clang::CXXConstructorDecl *ctor : pattern->ctors()) {
			if (!ctor->isCopyConstructor()) continue;
			declared = true;
			if (!ctor->isDeleted()) return false;
		}

		return declared || pattern->hasUserDeclaredMoveConstructor() || pattern->hasUserDeclaredMoveAssignment();
	}

	// Can an instance of *record* be constructed as copy of another one?  Told
	// from the declarations, see `isCopyAssignable`.
	bool isCopyConstructible(const clang::CXXRecordDecl *record, bool isBase = false) {
		// A `std::vector<std::unique_ptr<T>>` instantiates the element on use.
		if (!record->hasDefinition()) return !isMoveOnlyTemplate(record);

		record = record->getDefinition();
		if (record->isDependentType() || record->isInvalidDecl()) return true;

		bool declared = false;
		for (const clang::CXXConstructorDecl *ctor : record->ctors()) {
			if (!ctor->isCopyConstructor()) continue;
			declared = true;
			if (ctor->isDeleted()) continue;
			if (ctor->getAccess() == clang::AS_public || (isBase && ctor->getAccess() == clang::AS_protected))
				return !in(record);
		}

		if (declared) return false;

		// The implicit copy constructor is deleted in these cases.
		if (record->hasUserDeclaredMoveConstructor() || record->hasUserDeclaredMoveAssignment()) return false;

		for (const clang::CXXBaseSpecifier &base : record->bases()) {
			const clang::CXXRecordDecl *baseRecord = base.getType()->getAsCXXRecordDecl();
			if (baseRecord && !isCopyConstructible(baseRecord, true)) return false;
		}

		for (const clang::FieldDecl *field : record->fields()) {
			if (field->getType()->isRValueReferenceType()) return false;

			clang::QualType type = record->getASTContext().getBaseElementType(field->getType());
			const clang::CXXRecordDecl *fieldRecord = type->getAsCXXRecordDecl();
			if (!fieldRecord) continue;
			if (!isCopyConstructible(fieldRecord)) return false;
			if (record->isUnion() && !fieldRecord->hasTrivialCopyConstructor()) return false;
		}

		return !in(record);
	}

	llvm::SmallPtrSet<const clang::CXXRecordDecl *, 8> m_visited;
};

// Can *record* be constructed by a constructor inherited from *base*, which
// initializes nothing else?
static bool canInheritConstructors(const clang::CXXRecordDecl *record, const clang::CXXRecordDecl *base) {
	auto isInitialized = [](clang::QualType type) {
		if (type->isReferenceType()) return false;

		const clang::CXXRecordDecl *typeRecord = type->getBaseElementTypeUnsafe()->getAsCXXRecordDecl();
		if (!typeRecord) return !type.isConstQualified();

		typeRecord = typeRecord->getDefinition();
		if (!typeRecord || !typeRecord->hasDefaultConstructor()) return false;
		return llvm::none_of(typeRecord->ctors(), [](const clang::CXXConstructorDecl *ctor) {
			return ctor->isDefaultConstructor() && (ctor->isDeleted() || ctor->getAccess() == clang::AS_private);
		});
	};

	for (const clang::CXXBaseSpecifier &specifier : record->bases()) {
		const clang::CXXRecordDecl *other = specifier.getType()->getAsCXXRecordDecl();
		if (!other || specifier.isVirtual()) return false;
		if (other->getCanonicalDecl() != base->getCanonicalDecl() && !isInitialized(specifier.getType())) return false;
	}

	return llvm::all_of(record->fields(), [&](const clang::FieldDecl *field) {
		return field->hasInClassInitializer() || isInitialized(field->getType());
	});
}

// Does *record* inherit the constructor *ctor* by `using Base::Base;`?  It
// doesn't if it has one of the same arguments itself.
static bool inheritsConstructor(const clang::CXXRecordDecl *record, const clang::CXXConstructorDecl *ctor) {
	if (ctor->isDefaultConstructor() || ctor->isCopyOrMoveConstructor()) return false;
	if (ctor->getParent()->isDependentType() || !canInheritConstructors(record, ctor->getParent())) return false;

	clang::ASTContext &ctx = record->getASTContext();
	return llvm::none_of(record->ctors(), [&](const clang::CXXConstructorDecl *own) {
		if (own->isInheritingConstructor() || own->getNumParams() != ctor->getNumParams()) return false;

		for (unsigned i = 0; i < own->getNumParams(); i++) {
			if (!ctx.hasSameUnqualifiedType(own->getParamDecl(i)->getType(), ctor->getParamDecl(i)->getType())) return false;
		}
		return true;
	});
}

bool RecordMatchHandler::runOnRecord(Class &klass, const clang::CXXRecordDecl *record) {
	const auto *typeInfoResult = m_document.findTypeInfoResult(klass.name);

	// `std::is_default_constructible` is false for an abstract class, which
	// a subclass still constructs through its default constructor.  The same
	// goes for the copy constructor.
	klass.hasDefaultConstructor = record->hasDefaultConstructor() &&
		(record->isAbstract() || !(typeInfoResult && !typeInfoResult->isDefaultConstructible));
	klass.hasCopyConstructor = record->hasCopyConstructorWithConstParam() &&
		(record->isAbstract() || !(typeInfoResult && !typeInfoResult->isCopyConstructible));
	klass.isCopyAssignable = isCopyAssignable(record);

	bool hasUncopyableElements = UncopyableElements().in(record);
	if (hasUncopyableElements) klass.hasCopyConstructor = klass.isCopyAssignable = false;

	klass.hasUserDeclaredConstructor = record->hasUserDeclaredConstructor();
	klass.isAbstract = record->isAbstract();
	klass.isFinal = record->isEffectivelyFinal();
	klass.isPolymorphic = record->isPolymorphic();
	klass.isTriviallyCopyable = record->isTriviallyCopyable();
	klass.isStandardLayout = record->isStandardLayout();
	klass.typeKind = record->getTagKind();
	klass.doc = TypeHelper::docComment(record);

	clang::QualType recordType = TypeHelper::recordType(record);
	clang::TypeInfo typeInfo = record->getASTContext().getTypeInfo(recordType);
	klass.byteSize = typeInfo.Width / 8;
	if (!record->isDependentType() && !record->isInvalidDecl())
		klass.packAlignment = packAlignment(record);

	for (clang::CXXBaseSpecifier base : record->bases()) {
		BaseClass b = handleBaseClass(base);

		// A base may not be at offset 0, then a pointer to it differs.
		if (!b.isVirtual && !record->isDependentType() && !record->isInvalidDecl()) {
			const clang::ASTRecordLayout &layout = record->getASTContext().getASTRecordLayout(record);
			b.offset = layout.getBaseClassOffset(base.getType()->getAsCXXRecordDecl()).getQuantity();
		}

		klass.bases.push_back(b);
	}

	bool isPublic = record->isStruct(); // Default public for structs!
	bool isSignal = false; // Qt signal support
	int unnamedCount = 0;

	// Names the unnamed member *tag*.  Its type goes by the name of a class
	// known by a typedef too, like `point_t::Unnamed0`.
	auto nameMember = [&](clang::TagDecl *tag) {
		std::string ident = "Unnamed" + std::to_string(unnamedCount++);
		tag->setDeclName(&tag->getASTContext().Idents.get(ident));

		std::string name = klass.name + "::" + ident;
		if (TypeHelper::registeredTypeName(recordType)) TypeHelper::registerTypeName(TypeHelper::recordType(tag), name);
		return name;
	};

	for (clang::Decl *decl : record->decls()) {
		if (clang::CXXMethodDecl *method = llvm::dyn_cast<clang::CXXMethodDecl>(decl)) {
			if (hasUncopyableElements && isDefaultedCopy(method)) continue;

			// Made up by Clang for those used in a header, see `UsingDecl` below.
			auto *ctor = llvm::dyn_cast<clang::CXXConstructorDecl>(method);
			if (ctor && ctor->isInheritingConstructor()) continue;

			Method m;
			if (runOnMethod(m, klass, method, isSignal)) {
				klass.methods.push_back(m);
			}
		} else if (clang::UsingDecl *usingDecl = llvm::dyn_cast<clang::UsingDecl>(decl)) {
			// A base method re-exported by `using Base::method;`, like the
			// `lock` of Qt 5's `QRecursiveMutex : private QMutex`.
			for (clang::UsingShadowDecl *shadow : usingDecl->shadows()) {
				clang::CXXMethodDecl *method = llvm::dyn_cast<clang::CXXMethodDecl>(shadow->getTargetDecl());
				if (!method) continue;

				auto *ctor = llvm::dyn_cast<clang::CXXConstructorDecl>(method);
				if (ctor && !inheritsConstructor(record, ctor)) continue;

				Method m;
				if (runOnMethod(m, klass, method, isSignal)) {
					m.className = klass.name;
					m.access = ctor ? ctor->getAccess() : shadow->getAccess();
					klass.methods.push_back(m);
				}
			}
		} else if (clang::AccessSpecDecl *spec = llvm::dyn_cast<clang::AccessSpecDecl>(decl)) {
			isSignal = checkAccessSpecForSignal(spec);
		} else if (clang::FieldDecl *field = llvm::dyn_cast<clang::FieldDecl>(decl)) {
			Field f;
			if (runOnField(f, field)) {
				klass.fields.push_back(f);
			}
		} else if (clang::VarDecl *var = llvm::dyn_cast<clang::VarDecl>(decl)) {
			Field f;
			if (runOnStaticField(f, var)) {
				klass.fields.push_back(f);
			}
		} else if (clang::CXXRecordDecl *tag = llvm::dyn_cast<clang::CXXRecordDecl>(decl)) {
			if (!tag->getIdentifier() && !tag->isLambda()) {
				m_classesToRun.push_back(std::make_pair(tag, nameMember(tag)));
			}
		} else if (clang::EnumDecl *enumeration = llvm::dyn_cast<clang::EnumDecl>(decl)) {
			if (!enumeration->getIdentifier()) {
				Enum e;
				e.name = nameMember(enumeration);
				e.isAnonymous = true;
				EnumMatchHandler enumHandler {this->m_document, e.name};
				if (enumHandler.runOnEnum(e, enumeration)) {
					this->m_document.enums[e.name] = e;
				}
			}
		}
	}

	return true;
}

static void readDefaultValue(Field &f, const clang::ValueDecl *decl, const clang::Expr *init) {
	if (init) {
		f.hasDefault = true;
		clang::QualType qt = decl->getType();
		if (qt->isArithmeticType()) { // Don't read string literals here (yet).
			if (!TypeHelper::readValue(f.value, qt, decl->getASTContext(), init)) {
				f.value.clear();
			}
		}
	} else {
		f.hasDefault = false;
	}
}

bool RecordMatchHandler::runOnField(Field &f, const clang::FieldDecl *field) {
	f.name = field->getNameAsString();
	f.access = field->getAccess();
	f.doc = TypeHelper::docComment(field);

	if (field->isBitField()) {
		f.bitField = field->getBitWidth()->EvaluateKnownConstInt(field->getASTContext()).getZExtValue();
	}

	clang::ASTContext &ctx = field->getASTContext();
	clang::QualType qt = field->getType();
	if (field->getAccess() != clang::AS_private) qt = TypeHelper::accessibleType(qt, ctx);
	TypeHelper::qualTypeToType(f, qt, ctx);
	readDefaultValue(f, field, field->getInClassInitializer());

	// The layout, used to copy bit-fields into a `lib struct`.
	const clang::RecordDecl *record = field->getParent();
	if (!record->isDependentType() && !record->isInvalidDecl() && !qt->isIncompleteType()) {
		const clang::ASTRecordLayout &layout = ctx.getASTRecordLayout(record);
		f.bitOffset = layout.getFieldOffset(field->getFieldIndex());
		f.bitSize = ctx.getTypeSize(qt);
	}

	return true;
}

bool RecordMatchHandler::runOnStaticField(Field &f, const clang::VarDecl *var) {
	if (var->isStaticDataMember()) {
		f.name = var->getNameAsString();
		f.access = var->getAccess();
		f.isStatic = true;
		f.doc = TypeHelper::docComment(var);

		clang::ASTContext &ctx = var->getASTContext();
		clang::QualType qt = var->getType();
		if (var->getAccess() != clang::AS_private) qt = TypeHelper::accessibleType(qt, ctx);
		TypeHelper::qualTypeToType(f, qt, ctx);
		readDefaultValue(f, var, var->getAnyInitializer());

		return true;
	}

	return false;
}

bool RecordMatchHandler::checkAccessSpecForSignal(clang::AccessSpecDecl *spec) {
	clang::SourceRange range = spec->getSourceRange();
	clang::SourceManager &sourceMgr = spec->getASTContext().getSourceManager();
	std::string source = getSourceFromRange(range, sourceMgr);
	llvm::StringRef snippet = llvm::StringRef(source).rtrim(); // `signals :`

	return (snippet == "signals" || snippet == "Q_SIGNALS");
}

std::string RecordMatchHandler::getSourceFromRange(clang::SourceRange range, clang::SourceManager &sourceMgr) {
	std::pair<clang::FileID, unsigned> begin = sourceMgr.getDecomposedExpansionLoc(range.getBegin());
	std::pair<clang::FileID, unsigned> end = sourceMgr.getDecomposedExpansionLoc(range.getEnd());

	if (begin.first != end.first)
		return std::string();

	bool invalid = false;
	llvm::StringRef fileBuffer = sourceMgr.getBufferData(begin.first, &invalid);

	if (invalid)
		return std::string();

	unsigned int length = end.second - begin.second;
	return fileBuffer.substr(begin.second, length).str();
}

BaseClass RecordMatchHandler::handleBaseClass(const clang::CXXBaseSpecifier &base) {
	BaseClass b;

	b.isVirtual = base.isVirtual();
	b.inheritedConstructor = base.getInheritConstructors();
	b.access = base.getAccessSpecifier();

	// The base is named by its type rather than its declaration, so a template
	// instantiation keeps its arguments: `List<int>`, not `List`.  A typedef
	// is looked through, to name the class it refers to.
	const clang::CXXRecordDecl *record = base.getType()->getAsCXXRecordDecl();
	clang::ASTContext &ctx = record->getASTContext();
	clang::QualType type = base.getType().getUnqualifiedType();

	while (type->isTypedefNameType()) {
		type = type.getSingleStepDesugaredType(ctx);
	}

	if (auto name = TypeHelper::registeredTypeName(TypeHelper::recordType(record))) {
		b.name = *name;
	} else {
		b.name = TypeHelper::fullyQualifiedName(type, ctx);
	}

	return b;
}
