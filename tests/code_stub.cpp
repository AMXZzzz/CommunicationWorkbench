#include <QCoreApplication>
#include <QFile>
#include <QThread>

// Stand in for both Code.exe entry points without opening a user's editor or installing a VSIX.
int main(int argc, char **argv)
{
    QCoreApplication app(argc,argv);
    const auto args=app.arguments();
    if(args.size()==2 && args[1].endsWith("/Workbench.code-workspace") && QFile::exists(args[1])) {
        QFile receipt(args[1]+".opened");
        return receipt.open(QIODevice::Append) && receipt.write("open\n")==5 ? 0 : 1;
    }
    if(args.size()!=4 || !args[1].endsWith("/cli.js") || args[2]!="--install-extension"
       || !args[3].endsWith("/Workbench.vsix") || !QFile::exists(args[3])
       || qEnvironmentVariable("ELECTRON_RUN_AS_NODE")!="1")return 2;
    QThread::msleep(700);
    return 0;
}
