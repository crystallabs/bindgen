#include "common.hpp"
#include "bindgen_ast_consumer.hpp"

#include "clang/ASTMatchers/ASTMatchersMacros.h"
#include "llvm/ADT/StringMap.h"

#include "function_match_handler.hpp"
#include "record_match_handler.hpp"
#include "operator_match_handler.hpp"
#include "enum_match_handler.hpp"

#include "type_helper.hpp"

static llvm::cl::list<std::string> ClassList("c", llvm::cl::desc("Classes to inspect"), llvm::cl::value_desc("class"));
static llvm::cl::list<std::string> EnumList("e", llvm::cl::desc("Enums to inspect"), llvm::cl::value_desc("enum"));
static llvm::cl::list<std::string> MemberFunctionList("F", llvm::cl::desc("Free functions bound as methods of the class of their first parameter"), llvm::cl::value_desc("function"));

// we don't support `operator,` and `operator->*`
AST_MATCHER(clang::FunctionDecl, isOverloadedOperator) {
	const auto oo = Node.getOverloadedOperator();
	return oo != clang::OO_None && oo != clang::OO_Comma && oo != clang::OO_ArrowStar;
}

// Anchors the configured *name* in the global scope, as `hasName("Node")`
// matches `List::Node` too.
static std::string anchored(const std::string &name) {
	return name.compare(0, 2, "::") == 0 ? name : "::" + name;
}

// Passes a declaration on to the handler of the name it's configured under.
// A matcher per name would try each of them on every declaration.
template< typename Handler >
class NameDispatcher : public clang::ast_matchers::MatchFinder::MatchCallback {
public:
	void add(const std::string &name, Handler *handler) {
		std::string full = anchored(name);
		this->m_byName[llvm::StringRef(full).rsplit("::").second].emplace_back(full, handler);
	}

	void run(const clang::ast_matchers::MatchFinder::MatchResult &result) override {
		for (const auto &node : result.Nodes.getMap()) {
			dispatch(node.second.template get<clang::NamedDecl>(), result);
		}
	}

protected:
	// `hasName` decides about the few candidates of the same unqualified name.
	void dispatch(const clang::NamedDecl *decl, const clang::ast_matchers::MatchFinder::MatchResult &result) {
		using namespace clang::ast_matchers;
		if (!decl || !decl->getIdentifier()) return;

		auto it = this->m_byName.find(decl->getName());
		if (it == this->m_byName.end()) return;

		for (const auto &candidate : it->second) {
			if (!match(namedDecl(hasName(candidate.first)), *decl, *result.Context).empty())
				candidate.second->run(result);
		}
	}

private:
	llvm::StringMap<std::vector<std::pair<std::string, Handler *>>> m_byName; // By unqualified name
};

// Passes a free function on to the handler of the class of its first parameter,
// by reference or by value like in `friend bool operator==(QDate lhs, QDate rhs)`.
class OperatorDispatcher : public NameDispatcher<OperatorMatchHandler> {
public:
	void add(const std::string &name, OperatorMatchHandler *handler) {
		this->m_registered[name] = handler;
		if (!RecordMatchHandler::isInstantiation(name)) NameDispatcher::add(name, handler);
	}

	void run(const clang::ast_matchers::MatchFinder::MatchResult &result) override {
		const auto *func = result.Nodes.getNodeAs<clang::FunctionDecl>("operatorDecl");
		clang::QualType type = func->getParamDecl(0)->getType().getNonReferenceType();

		// An instantiation is known by the name `gatherInstantiations` registered.
		if (auto name = TypeHelper::registeredTypeName(type)) {
			auto it = this->m_registered.find(*name);
			if (it != this->m_registered.end()) return it->second->run(result);
		}

		dispatch(type->getAsCXXRecordDecl(), result);
	}

private:
	std::map<std::string, OperatorMatchHandler *> m_registered;
};

BindgenASTConsumer::BindgenASTConsumer(Document &doc)
	: m_functionHandler(nullptr), m_document(doc)
{
	this->m_matchFinders.push_back(makeBasicMatchFinder());

	// The operator methods rely on the document having been populated with
	// the classes, so a separate AST pass is necessary.
	this->m_matchFinders.push_back(makeDependentMatchFinder());
}

BindgenASTConsumer::~BindgenASTConsumer() {
}

void BindgenASTConsumer::InitializeSema(clang::Sema &sema) { TypeHelper::setSema(&sema); }
void BindgenASTConsumer::ForgetSema() { TypeHelper::setSema(nullptr); }

clang::ast_matchers::MatchFinder BindgenASTConsumer::makeBasicMatchFinder() {
	using namespace clang::ast_matchers;

	MatchFinder finder {this->m_matchFinderOpts};

	auto classes = std::make_unique<NameDispatcher<RecordMatchHandler>>();
	for (const std::string &className : ClassList) {
		auto handler = std::make_unique<RecordMatchHandler>(m_document, className);

		// Instantiations can't be matched by name, see `gatherInstantiations`.
		// A typedef of one is matched by nothing, and is found there too.
		if (!RecordMatchHandler::isInstantiation(className)) {
			classes->add(className, handler.get());
		}

		this->m_classHandlers.push_back(std::move(handler));
	}

	finder.addMatcher(cxxRecordDecl(isDefinition()).bind("recordDecl"), classes.get());
	this->m_dispatchers.push_back(std::move(classes));

	if (FunctionMatchHandler::isActive()) {
		auto handler = std::make_unique<FunctionMatchHandler>(m_document);

		finder.addMatcher(functionDecl(unless(cxxMethodDecl())).bind("functionDecl"), handler.get());
		this->m_functionHandler = std::move(handler);
	}

	auto enums = std::make_unique<NameDispatcher<EnumMatchHandler>>();
	for (const std::string &enumName : EnumList) {
		auto handler = std::make_unique<EnumMatchHandler>(m_document, enumName);

		enums->add(enumName, handler.get());
		this->m_enumHandlers.push_back(std::move(handler));
	}

	finder.addMatcher(enumDecl().bind("enumDecl"), enums.get());
	finder.addMatcher(typedefNameDecl().bind("typedefNameDecl"), enums.get());
	this->m_dispatchers.push_back(std::move(enums));

	return finder;
}

clang::ast_matchers::MatchFinder BindgenASTConsumer::makeDependentMatchFinder() {
	using namespace clang::ast_matchers;

	MatchFinder finder {this->m_matchFinderOpts};

	auto operators = std::make_unique<OperatorDispatcher>();
	for (const std::string &className : ClassList) {
		auto handler = std::make_unique<OperatorMatchHandler>(m_document, className);

		operators->add(className, handler.get());
		this->m_operatorHandlers.push_back(std::move(handler));
	}

	finder.addMatcher(functionDecl(
		isOverloadedOperator(),
		unless(cxxMethodDecl()),
		hasParameter(0, anything())).bind("operatorDecl"), operators.get());

	// Free functions configured in `member_functions`, like `qHash`, are bound
	// as methods of the class of their first parameter, like the operators above.
	if (!MemberFunctionList.empty()) {
		std::vector<llvm::StringRef> names(MemberFunctionList.begin(), MemberFunctionList.end());
		finder.addMatcher(functionDecl(
			hasAnyName(names),
			unless(cxxMethodDecl()),
			hasParameter(0, anything())).bind("operatorDecl"), operators.get());
	}

	this->m_dispatchers.push_back(std::move(operators));

	return finder;
}

void BindgenASTConsumer::HandleTranslationUnit(clang::ASTContext &ctx) {
	TypeHelper::clearTypeNames();
	std::vector<std::pair<size_t, const clang::CXXRecordDecl *>> instantiations = this->gatherInstantiations(ctx);
	this->gatherTypeInfo(ctx);

	// Before matching, as the operators are added to the classes.
	for (const auto &instantiation : instantiations) {
		this->m_classHandlers[instantiation.first]->runOnInstantiation(instantiation.second);
	}

	for (auto &finder : this->m_matchFinders) {
		finder.matchAST(ctx);
	}

	for (auto &handler : this->m_classHandlers) {
		handler->finish();
	}

	// Clang doesn't instantiate templates after a fatal error, like a header
	// which wasn't found, so most of the result would be missing.  It only knows
	// of one once there's another diagnostic, so make up an ignored one.
	clang::DiagnosticsEngine &diagnostics = ctx.getDiagnostics();
	diagnostics.Report(diagnostics.getCustomDiagID(clang::DiagnosticsEngine::Ignored, "end of the headers"));
	if (diagnostics.hasFatalErrorOccurred())
		this->m_document.errors.push_back("The headers couldn't be parsed because of the fatal error above");

	this->m_document.translationUnits++;
}

static void runTypeInfoResult(TypeInfoResult &info, const clang::ClassTemplateSpecializationDecl *spec, clang::ASTContext &ctx) {
	for (clang::Decl *decl : spec->decls()) {
		if (auto var_decl = llvm::dyn_cast<clang::VarDecl>(decl)) {
			bool *trait = llvm::StringSwitch<bool *>(var_decl->getName())
				.Case("isDefaultConstructible", &info.isDefaultConstructible)
				.Case("isCopyConstructible", &info.isCopyConstructible)
				.Default(nullptr);
			if (!trait) continue;

			LiteralData data;
			TypeHelper::readValue(data, var_decl->getType(), ctx, var_decl->getInit());
			if (data.kind == LiteralData::BoolKind) *trait = data.container.bool_value;
		}
	}
}

void BindgenASTConsumer::gatherTypeInfo(clang::ASTContext &ctx) {
	for (auto decl : ctx.getTranslationUnitDecl()->decls()) {
		if (auto spec = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(decl)) {
			if (spec->getQualifiedNameAsString() == "BindgenTypeInfo") {
				clang::QualType qt = spec->getTemplateArgs()[0].getAsType();
				std::string fullName = TypeHelper::registeredTypeName(qt).value_or(
					TypeHelper::fullyQualifiedName(qt, ctx));
				TypeInfoResult &info = m_document.type_infos[fullName];
				runTypeInfoResult(info, spec, ctx);
			}
		}
	}
}

// The template arguments written in the instantiation *name*, like `int` and
// `std::string` of `Map<int, std::string>`, or `char` of `List<int>::Pair<char>`.
static std::vector<std::string> writtenTemplateArguments(const std::string &name) {
	std::vector<std::string> arguments;
	size_t close = name.rfind('>');
	if (close == std::string::npos) return arguments;

	// Find the opening bracket of the last argument list.
	size_t open = close;
	int depth = 1;
	while (depth > 0 && open > 0) {
		open--;
		if (name[open] == '>') depth++;
		if (name[open] == '<') depth--;
	}
	if (depth > 0) return arguments;

	std::string current;

	for (size_t i = open + 1; i < close; i++) {
		char c = name[i];

		if (c == '<' || c == '(') depth++;
		if (c == '>' || c == ')') depth--;

		if (c == ',' && depth == 0) {
			arguments.push_back(current);
			current.clear();
		} else {
			current += c;
		}
	}

	arguments.push_back(current);

	for (std::string &argument : arguments) {
		size_t first = argument.find_first_not_of(' ');
		size_t last = argument.find_last_not_of(' ');
		argument = first == std::string::npos ? "" : argument.substr(first, last - first + 1);
	}

	return arguments;
}

// Names the type arguments of the *instantiation* as they are written in its
// configured *name*.  Clang stores them canonically, so a typedef like
// `std::string` would otherwise appear as `std::basic_string<char, ...>` in
// the members of the instantiation.
static void registerArgumentNames(const clang::CXXRecordDecl *instantiation, const std::string &name) {
	auto spec = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(instantiation);
	if (!spec) return;

	const clang::TemplateArgumentList &arguments = spec->getTemplateArgs();
	std::vector<std::string> written = writtenTemplateArguments(name);

	for (size_t i = 0; i < written.size() && i < arguments.size(); i++) {
		const clang::TemplateArgument &argument = arguments[i];
		if (argument.getKind() != clang::TemplateArgument::Type || written[i].empty()) continue;

		// Only a specialization has an unwieldy canonical name.  The name counts
		// for all uses of the type: a plain class would go by the `Alias` or
		// `const Foo` written here everywhere.
		clang::QualType type = argument.getAsType();
		const clang::CXXRecordDecl *record = type->getAsCXXRecordDecl();
		if (!record || !llvm::isa<clang::ClassTemplateSpecializationDecl>(record)) continue;
		if (type.hasLocalQualifiers()) continue;

		if (!TypeHelper::registeredTypeName(type)) {
			TypeHelper::registerTypeName(type, written[i]);
		}
	}
}

std::vector<std::pair<size_t, const clang::CXXRecordDecl *>> BindgenASTConsumer::gatherInstantiations(clang::ASTContext &ctx) {
	std::vector<std::pair<size_t, const clang::CXXRecordDecl *>> result;

	for (auto decl : ctx.getTranslationUnitDecl()->decls()) {
		auto spec = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(decl);
		if (!spec || spec->getQualifiedNameAsString() != "BindgenInstantiation") continue;

		const clang::TemplateArgumentList &args = spec->getTemplateArgs();
		uint64_t index = args[0].getAsIntegral().getZExtValue();
		if (index >= ClassList.size()) continue;

		// `BindgenInstantiation` made the record complete, unless it's invalid.
		// A plain class, which isn't a template specialization, is matched by
		// its name instead; a typedef of a specialization, like `QMatrix3x3`
		// for `QGenericMatrix<3, 3, float>`, is found here only.  So is a class
		// nested in a specialization, like `List<int>::Node`.
		const clang::CXXRecordDecl *record = args[1].getAsType()->getAsCXXRecordDecl();
		if (!record) continue;

		// And so is a structure listed by a typedef, like `typedef struct { } Point`
		// or `typedef struct point_s { } point_t`.  If it's also listed by name,
		// both are exported, and the types referring to it keep that name.
		bool instantiation = llvm::isa<clang::ClassTemplateSpecializationDecl>(record) ||
			RecordMatchHandler::isInstantiation(ClassList[index]);
		if (!instantiation && record->getIdentifier()) {
			std::string name = anchored(record->getQualifiedNameAsString());
			bool byName = name == anchored(ClassList[index]);
			if (!byName && llvm::any_of(ClassList, [&](const std::string &other) { return anchored(other) == name; })) {
				if (record->getDefinition() && !record->isInvalidDecl())
					result.push_back(std::make_pair(index, record->getDefinition()));
				continue;
			}

			if (!record->getDefinition()) {
				if (!byName) TypeHelper::registerTypeName(TypeHelper::recordType(record), ClassList[index]);
				this->m_classHandlers[index]->runOnDeclaration(record);
				continue;
			}

			if (byName) continue;
		}

		if (record->getDefinition() && !record->isInvalidDecl()) {
			TypeHelper::registerTypeName(TypeHelper::recordType(record), ClassList[index]);
			registerArgumentNames(record->getDefinition(), ClassList[index]);
			result.push_back(std::make_pair(index, record->getDefinition()));
		}
	}

	return result;
}
