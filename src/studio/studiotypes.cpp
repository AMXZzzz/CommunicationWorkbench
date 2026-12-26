#include "studiotypes.h"
#include "eventhistory.h"
#include "extensionworkspace.h"
#include <QtQml/qqml.h>
#include "solutionexporter.h"
#include "extensionprocess.h"
#include "studiorouter.h"
#include "hookcoordinator.h"
#include "accountsession.h"
#include "avatarcrop.h"

void registerStudioTypes(bool serving)
{
    qmlRegisterType<HookCoordinator>("Workbench.Operations", 1, 0, "HookCoordinator");
    if (serving) return;
    qmlRegisterType<EventHistory>("Workbench.Editor", 1, 0, "EventHistory");
    qmlRegisterType<ExtensionWorkspace>("Workbench.Editor", 1, 0, "ExtensionWorkspace");
    qmlRegisterType<SolutionExporter>("Workbench.Editor", 1, 0, "SolutionExporter");
    qmlRegisterAnonymousType<ExtensionProcess>("Workbench.Editor", 1);
    qmlRegisterType<StudioRouter>("Workbench.Editor", 1, 0, "StudioRouter");
    qmlRegisterType<AccountSession>("Workbench.Editor", 1, 0, "AccountSession");
    qmlRegisterType<AvatarCrop>("Workbench.Editor", 1, 0, "AvatarCrop");
}
