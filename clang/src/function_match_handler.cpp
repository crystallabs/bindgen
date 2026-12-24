#include "common.hpp"
#include "function_match_handler.hpp"
#include "type_helper.hpp"

static llvm::cl::opt<std::string> FunctionRegex("f", llvm::cl::desc("Functions to inspect"), llvm::cl::value_desc("function regex"));

FunctionMatchHandler::FunctionMatchHandler(Document &doc)
	: m_document(doc), m_regex(FunctionRegex)
{
}

bool FunctionMatchHandler::isActive() {
	return FunctionRegex.empty() == false;
}

void FunctionMatchHandler::run(const clang::ast_matchers::MatchFinder::MatchResult &result) {
	const clang::FunctionDecl *func = result.Nodes.getNodeAs<clang::FunctionDecl>("functionDecl");
	if (!func) return;

	// A method defined out of its class isn't a function, a template has no
	// concrete signature, and a deleted function can't be called.
	if (llvm::isa<clang::CXXMethodDecl>(func)) return;
	if (func->isTemplated() || func->getTemplatedKind() != clang::FunctionDecl::TK_NonTemplate) return;
	if (func->isDeleted()) return;

	runOnFunction(func);
}

bool FunctionMatchHandler::isFunctionInteresting(const std::string &name) const {
	return this->m_regex.isMatch(name);
}

static std::string getFunctionParentName(const std::string &fullName, const std::string &funcName) {
	if (funcName == fullName) {
		return "::";
	} else {
		int parentLen = fullName.size() - funcName.size() - 2; // Substract "::" too
		return fullName.substr(0, parentLen);
	}
}

// Can *func* be called by its name as C function?  The library has no symbol of
// a `static` or `inline` one.
static bool isExternC(const clang::FunctionDecl *func) {
	if (!func->isExternallyVisible() || func->isInlined()) return false;
	return func->isExternC() || func->isInExternCContext();
}

static Method buildMethod(const clang::FunctionDecl *func, const std::string &fullName) {
	Method m;
	m.name = func->getNameAsString();
	m.className = getFunctionParentName(fullName, m.name);
	m.type = Method::StaticMethod;
	m.isConst = false;
	m.isVirtual = false;
	m.isPure = false;
	m.isExternC = isExternC(func);
	m.isDeprecated = func->hasAttr<clang::DeprecatedAttr>();
	m.access = clang::AS_public; // Global functions are always public
	m.doc = TypeHelper::docComment(func);

	clang::ASTContext &ctx = func->getASTContext();
	m.returnType = TypeHelper::qualTypeToType(func->getReturnType(), ctx);
	TypeHelper::addFunctionParameters(func, m);

	return m;
}

void FunctionMatchHandler::runOnFunction(const clang::FunctionDecl *func) {
	std::string fullName = func->getQualifiedNameAsString();

	if (isFunctionInteresting(fullName)) {
		this->m_document.functions.push_back(buildMethod(func, fullName));
	}
}
