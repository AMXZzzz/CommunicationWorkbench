#include "csharphighlighter.h"
#include "solutionexporter.h"
#include "extensionprocess.h"
#include "accountsession.h"
#include "avatarcrop.h"

void registerStudioTypes()
{
    qmlRegisterType<CSharpHighlighter>("Workbench.Editor", 1, 0, "CSharpHighlighter");
    qmlRegisterType<SolutionExporter>("Workbench.Editor", 1, 0, "SolutionExporter");
    qmlRegisterType<ExtensionProcess>("Workbench.Editor", 1, 0, "ExtensionProcess");
    qmlRegisterType<AccountSession>("Workbench.Editor", 1, 0, "AccountSession");
    qmlRegisterType<AvatarCrop>("Workbench.Editor", 1, 0, "AvatarCrop");
}

void CSharpHighlighter::highlightBlock(const QString &text)
{
    static const QRegularExpression tokens(QStringLiteral(
        R"cs((//.*|/\*.*?\*/)|(\$?"(?:\\.|[^"\\])*"?)|\b(using|namespace|public|private|protected|internal|class|sealed|override|static|void|var|string|bool|int|float|double|short|long|async|new|true|false|null|const|readonly|this)\b|\b(await|return|foreach|in|if|else|try|catch|throw|for|while|switch|case)\b|(\b\d+(?:\.\d+)?[fdm]?\b)|(\b\w+(?=\s*\())|(\b[A-Z]\w*\b)|((?<=\.)\w+))cs"),
        QRegularExpression::UseUnicodePropertiesOption);
    static const QColor colors[] = {QColor("#72a95c"), QColor("#e3a181"), QColor("#65adf1"),
        QColor("#d58ed2"), QColor("#b5cea8"), QColor("#e4d99e"), QColor("#59c8b1"), QColor("#a6dafa")};
    auto matches = tokens.globalMatch(text);
    while (matches.hasNext()) {
        const auto match = matches.next();
        setFormat(match.capturedStart(), match.capturedLength(), colors[match.lastCapturedIndex() - 1]);
    }
}
