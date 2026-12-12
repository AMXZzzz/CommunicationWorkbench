#include "protocolplugin.h"
#include <QObject>

class TestCodec final : public QObject, public WorkbenchProtocolPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID WorkbenchProtocolPlugin_iid)
    Q_INTERFACES(WorkbenchProtocolPlugin)
public:
    QStringList protocolIds() const override { return {"test-echo-codec"}; }
    QStringList transports(const QString &) const override { return {"tcp"}; }
    WorkbenchProtocolRequest request(const QVariantMap &,const QVariantMap &variable,bool write,
                                     const QString &value,quint64 sequence) override
    {
        const auto id=QByteArray::number(sequence);
        return {id+" "+(write?"W ":"R ")+variable.value("address").toByteArray()+" "+value.toUtf8()+'\n',{{"id",id}},{}};
    }
    bool takeResponse(const QVariantMap &context,QByteArray &buffer,QString &value,QString &) override
    {
        const auto prefix=context.value("id").toByteArray()+" ";
        while (buffer.contains('\n')) {
            const auto end=buffer.indexOf('\n');
            const auto line=buffer.first(end);
            buffer.remove(0,end+1);
            if (line.startsWith(prefix)) {
                value=QString::fromUtf8(line.sliced(prefix.size()));
                return true;
            }
        }
        return false;
    }
};
#include "testcodec.moc"
