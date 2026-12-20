#include "solutionexporter.h"

#include <QDir>
#include <QCoreApplication>
#include <QFile>
#include <QRegularExpression>
#include <QTemporaryDir>
#include <QUuid>

namespace {
bool validName(const QString &name)
{
    static const QRegularExpression invalid(QStringLiteral(R"re([\\/:*?"<>|\x00-\x1F])re"));
    static const QRegularExpression reserved(QStringLiteral("^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])($|\\.)"),
                                             QRegularExpression::CaseInsensitiveOption);
    return !name.isEmpty() && name == name.trimmed() && !name.endsWith('.')
        && !invalid.match(name).hasMatch() && !reserved.match(name).hasMatch();
}

bool saveText(const QString &fileName, const QString &text)
{
    QFile file(fileName);
    const auto bytes = text.toUtf8();
    return file.open(QIODevice::WriteOnly | QIODevice::NewOnly)
        && file.write(bytes) == bytes.size() && file.flush();
}

QString solution(const QString &id)
{
    const auto guid = QUuid::createUuid().toString().toUpper();
    return QStringLiteral(
        "Microsoft Visual Studio Solution File, Format Version 12.00\n"
        "# Visual Studio Version 17\n"
        "Project(\"{9A19103F-16F7-4668-BE54-9A1E7A4F7556}\") = \"%1\", \"%1\\%1.csproj\", \"%2\"\n"
        "EndProject\n"
        "Global\n"
        "\tGlobalSection(SolutionConfigurationPlatforms) = preSolution\n"
        "\t\tDebug|Any CPU = Debug|Any CPU\n"
        "\t\tRelease|Any CPU = Release|Any CPU\n"
        "\tEndGlobalSection\n"
        "\tGlobalSection(ProjectConfigurationPlatforms) = postSolution\n"
        "\t\t%2.Debug|Any CPU.ActiveCfg = Debug|Any CPU\n"
        "\t\t%2.Debug|Any CPU.Build.0 = Debug|Any CPU\n"
        "\t\t%2.Release|Any CPU.ActiveCfg = Release|Any CPU\n"
        "\t\t%2.Release|Any CPU.Build.0 = Release|Any CPU\n"
        "\tEndGlobalSection\n"
        "EndGlobal\n").arg(id, guid).replace('\n', QStringLiteral("\r\n"));
}
}

QVariantMap SolutionExporter::write(const QUrl &parent, const QString &id, const QVariantList &entries) const
{
    auto fail = [](const QString &message) { return QVariantMap{{"error", message}}; };
    static const QRegularExpression identifier(QStringLiteral("^[A-Za-z_][A-Za-z0-9_]{0,31}$"));
    if (!parent.isLocalFile() || !QDir(parent.toLocalFile()).exists())
        return fail("请选择本机目录");
    if (!validName(id) || !identifier.match(id).hasMatch()) return fail("解决方案名称无效");
    const QDir target(parent.toLocalFile());
    if (target.exists(id)) return fail("已有同名文件夹，请另选导出目录。现有文件未更改。");

    // Build a new sibling, then publish it as a unit. Never merge into a VS checkout.
    QTemporaryDir temp(target.filePath(".studio-XXXXXX"));
    if (!temp.isValid()) return fail(temp.errorString());
    const QDir root(temp.path());
    const QDir project(root.filePath(id));
    if (!root.mkdir(id) || !saveText(root.filePath(id + ".sln"), solution(id))
        || !saveText(project.filePath(id + ".csproj"), QStringLiteral(
            "<Project Sdk=\"Microsoft.NET.Sdk\">\n"
            "  <PropertyGroup>\n"
            "    <TargetFramework>net10.0-windows</TargetFramework>\n"
            "    <UseWPF>true</UseWPF>\n"
            "    <RootNamespace>Workshop</RootNamespace>\n"
            "    <EnableDynamicLoading>true</EnableDynamicLoading>\n"
            "    <Nullable>enable</Nullable>\n"
            "    <ImplicitUsings>enable</ImplicitUsings>\n"
            "  </PropertyGroup>\n"
            "  <ItemGroup><Compile Include=\"../Workbench.g.cs\" Link=\"Generated/Workbench.g.cs\" /></ItemGroup>\n"
            "  <ItemGroup><Compile Include=\"../../Shared/Topics.cs\" Link=\"Topics.cs\" /></ItemGroup>\n"
            "  <ItemGroup><Reference Include=\"Workbench.SDK\"><HintPath>../Workbench.SDK.dll</HintPath></Reference></ItemGroup>\n"
            "</Project>\n"))) return fail("无法创建解决方案或项目文件");
    if (!QFile::copy(QCoreApplication::applicationDirPath()+"/extensions/Workbench.SDK.dll",root.filePath("Workbench.SDK.dll")))
        return fail("无法复制 Workbench.SDK.dll，请检查扩展组件");
    if (!QFile::copy(QCoreApplication::applicationDirPath()+"/extensions/Workbench.SDK.xml",root.filePath("Workbench.SDK.xml")))
        return fail("无法复制 Workbench.SDK.xml，请检查扩展组件");
    for (const auto &entry : entries) {
        const auto row = entry.toMap();
        const auto path = row.value("path").toString();
        const auto parts = path.split('/');
        for (const auto &part : parts)
            if (!validName(part)) return fail("名称无效：" + path);
        if (row.value("folder").toBool()) {
            if (!project.mkpath(path)) return fail("无法创建文件夹：" + path);
        } else if (!path.endsWith(".cs") || !row.contains("source")
                   || !saveText(project.filePath(path), row.value("source").toString())) {
            return fail("无法保存源码：" + path);
        }
    }
    if (!QDir().rename(temp.path(),target.filePath(id))) return fail("无法导出，请检查目录权限或同名文件夹");
    temp.setAutoRemove(false);
    return {{"solution", target.filePath(id + "/" + id + ".sln")}};
}
