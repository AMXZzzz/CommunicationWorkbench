#pragma once

#include <QQuickTextDocument>
#include <QRegularExpression>
#include <QSyntaxHighlighter>
#include <QtQml/qqml.h>

// Lexical highlighting for the UI preview. Does not compile or evaluate the draft.
class CSharpHighlighter : public QSyntaxHighlighter
{
    Q_OBJECT
public:
    explicit CSharpHighlighter(QObject *parent = nullptr) : QSyntaxHighlighter(parent) {}
    Q_INVOKABLE void attach(QQuickTextDocument *text) { setDocument(text->textDocument()); }

protected:
    void highlightBlock(const QString &text) override;
};

void registerStudioTypes();
