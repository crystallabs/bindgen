#include "common.hpp"
#include "preprocessor_handler.hpp"

#include "clang/Lex/Preprocessor.h"
#include "clang/Lex/MacroInfo.h"

static llvm::cl::opt<std::string> MacroChecker("m", llvm::cl::desc("Macros to copy"), llvm::cl::value_desc("regex"));

PreprocessorHandler::PreprocessorHandler(Document &doc, clang::Preprocessor &preprocessor)
		: m_preprocessor(preprocessor), m_document(doc), m_regex(MacroChecker)
{
}

bool PreprocessorHandler::isActive() {
	return MacroChecker.empty() == false;
}

bool PreprocessorHandler::isMacroInteresting(const std::string &name) {
	return this->m_regex.isMatch(name);
}

void PreprocessorHandler::MacroDefined(const clang::Token &token, const clang::MacroDirective *md) {
	if (md->getMacroInfo()->isBuiltinMacro())
		return;

	std::string name = std::string(token.getIdentifierInfo()->getName());
	if (!isMacroInteresting(name)) {
		return; // Skip!
	}

	// Store it
	Macro m;
	m.name = name;

	if (initializeMacro(m, token, md)) {
		// A redefinition replaces the macro, only its last value is evaluated.
		auto known = this->m_indices.find(name);
		if (known != this->m_indices.end()) {
			this->m_document.macros[known->second] = m;
		} else {
			this->m_indices[name] = this->m_document.macros.size();
			this->m_document.macros.push_back(m);
		}
	}
}

static void tryCopyArguments(Macro &m, const clang::MacroInfo *info) {
	if (info->param_empty()) return;

	auto iter = info->param_begin();
	for (auto end = info->param_end(); iter + 1 != end; ++iter) {
		m.arguments.push_back(std::string((*iter)->getName()));
	}

	// The last argument may be variadic.  C99 calls it `__VA_ARGS__`, which
	// isn't listed.  The GNU extension (`args...`) gives it a name.
	m.isVarArg = info->isVariadic();

	if (!info->isC99Varargs()) {
		m.arguments.push_back(std::string((*iter)->getName()));
	}
}

static std::string readMacroValue(const clang::MacroInfo *info, clang::Preprocessor &preprocessor) {
	llvm::SmallString<128> spellingBuffer;
	std::string buffer;
	llvm::raw_string_ostream value(buffer);

	bool first = true;
	for (const auto &token : info->tokens()) {
		if (!first && token.hasLeadingSpace())
			value << ' ';

		first = false;
		value << preprocessor.getSpelling(token, spellingBuffer);
	}

	return value.str();
}

bool PreprocessorHandler::initializeMacro(Macro &m, const clang::Token &token, const clang::MacroDirective *md) {
	const clang::IdentifierInfo *identifier = token.getIdentifierInfo();
	const clang::MacroInfo *info = md->getMacroInfo();

	m.isFunction = info->isFunctionLike();
	m.isVarArg = false;

	tryCopyArguments(m, info);
	m.value = readMacroValue(info, this->m_preprocessor);

	return true; // Okay!
}
