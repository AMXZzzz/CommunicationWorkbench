#include "studiotypes.h"
#include "eventhistory.h"
#include "extensionworkspace.h"
#include <QtQml/qqml.h>
#include "solutionexporter.h"
#include "extensionprocess.h"
#include "accountsession.h"
#include "avatarcrop.h"

void registerStudioTypes()
{
    qmlRegisterType<EventHistory>("Workbench.Editor", 1, 0, "EventHistory");
    qmlRegisterType<ExtensionWorkspace>("Workbench.Editor", 1, 0, "ExtensionWorkspace");
    qmlRegisterType<SolutionExporter>("Workbench.Editor", 1, 0, "SolutionExporter");
    qmlRegisterType<ExtensionProcess>("Workbench.Editor", 1, 0, "ExtensionProcess");
    qmlRegisterType<AccountSession>("Workbench.Editor", 1, 0, "AccountSession");
    qmlRegisterType<AvatarCrop>("Workbench.Editor", 1, 0, "AvatarCrop");
}
