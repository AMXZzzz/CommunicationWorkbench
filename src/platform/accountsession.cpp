#include "accountsession.h"
#include <QDir>
#include <QFile>
#include <QFutureWatcher>
#include <QJsonDocument>
#include <QJsonObject>
#include <QPasswordDigestor>
#include <QRandomGenerator>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QtConcurrent/QtConcurrentRun>

namespace {
const QStringList roles{"员工","操作员","工程师","管理员"};
bool validName(const QString &name)
{
    static const QRegularExpression valid(QStringLiteral(R"(^[\p{L}\p{N}_.-]{1,32}$)"));
    return valid.match(name).hasMatch();
}
QByteArray derive(const QString &password,const QByteArray &salt)
{
    return QPasswordDigestor::deriveKeyPbkdf2(QCryptographicHash::Sha256,password.toUtf8(),salt,600000,32);
}
QByteArray randomBytes()
{
    QByteArray bytes(16,Qt::Uninitialized);
    for(auto &byte:bytes)byte=char(QRandomGenerator::system()->generate() & 255);
    return bytes;
}
bool setSecret(QJsonObject &row,const QString &secret)
{
    const auto salt=randomBytes();
    const auto digest=derive(secret,salt);
    if(digest.size()!=32)return false;
    row["salt"]=QString::fromLatin1(salt.toBase64());
    row["hash"]=QString::fromLatin1(digest.toBase64());
    return true;
}
bool hasVerifier(const QJsonObject &row)
{
    return QByteArray::fromBase64(row["salt"].toString().toLatin1()).size()==16
        && QByteArray::fromBase64(row["hash"].toString().toLatin1()).size()==32;
}
bool matches(const QString &password,const QJsonObject &row)
{
    const auto expected=QByteArray::fromBase64(row["hash"].toString().toLatin1());
    const auto salt=QByteArray::fromBase64(row["salt"].toString().toLatin1());
    // Do the same work for an unknown user or an account without a recovery code.
    const auto actual=derive(password,salt.size()==16 ? salt : QByteArray(16, '\0'));
    if (salt.size()!=16 || expected.size()!=32 || actual.size()!=32) return false;
    int diff=0;
    for(int i=0;i<32;++i) diff |= actual[i]^expected[i];
    return diff==0;
}
QString normalizedCode(QString code)
{
    code.remove('-');
    code.remove(' ');
    return code.trimmed().toUpper();
}
struct Result {QString error; QJsonObject row; bool failedLogin=false; QString recoveryCode;};
}

AccountSession::AccountSession(QObject *parent)
    : AccountSession(QStandardPaths::writableLocation(QStandardPaths::AppLocalDataLocation)+"/accounts.json",parent) {}

AccountSession::AccountSession(const QString &path,QObject *parent) : QObject(parent),m_path(path)
{
    QFile f(path);
    if (!f.exists()) return;
    m_problem="无法读取账号库，请检查文件权限或恢复备份";
    if (!f.open(QIODevice::ReadOnly)) return;
    const auto doc=QJsonDocument::fromJson(f.readAll()).object();
    if(doc["version"].toInt()!=1)return;
    bool hasAdmin=false;
    for (const auto item:doc["accounts"].toArray()) {
        auto row=item.toObject();
        if(row["role"]=="查看员")row["role"]=roles.first();
        const auto name=row["name"].toString();
        if(!validName(name) || indexOf(name)>=0 || !roles.contains(row["role"].toString())
           || !row["enabled"].isBool() || !hasVerifier(row)) return;
        m_rows.append(row);
        if(row["role"]=="管理员" && row["enabled"].toBool())hasAdmin=true;
    }
    if(!hasAdmin)return;
    m_problem.clear();
    m_legacyHistory=!doc.contains("recentUsers");
    loadHistory(doc["recentUsers"].toVariant().toStringList());
}

QStringList AccountSession::roleNames() const { return roles; }

bool AccountSession::hasRecoveryCode() const
{
    const int index=indexOf(m_user);
    return index>=0 && hasVerifier(m_rows.at(index).toObject()["recovery"].toObject());
}

QStringList AccountSession::recentUsers() const
{
    QStringList result;
    for(const auto &name:m_recent){
        const int i=indexOf(name);
        if(i>=0 && m_rows.at(i).toObject()["enabled"].toBool())result.append(name);
    }
    return result;
}

void AccountSession::loadHistory(const QStringList &names)
{
    for(const auto &entry:names){
        const int i=indexOf(entry);
        if(i<0)continue;
        const auto name=m_rows.at(i).toObject()["name"].toString();
        if(!m_recent.contains(name))m_recent.append(name);
    }
}

void AccountSession::restoreLoginHistory(const QStringList &names)
{
    if(!m_legacyHistory || !m_recent.isEmpty())return;
    loadHistory(names);
    // The only administrator in a single-account legacy file signed in during setup.
    if(m_rows.size()==1 && m_recent.isEmpty())
        m_recent.append(m_rows.first().toObject()["name"].toString());
    emit changed();
}

int AccountSession::indexOf(const QString &name) const
{
    for(int i=0;i<m_rows.size();++i)
        if(m_rows.at(i).toObject()["name"].toString().compare(name,Qt::CaseInsensitive)==0)return i;
    return -1;
}

QString AccountSession::avatar() const
{
    const int index=indexOf(m_user);
    if(index<0)return {};
    const QString png=m_rows.at(index).toObject()["avatarPng"].toString();
    return png.isEmpty() ? QString{} : QStringLiteral("data:image/png;base64,")+png;
}

QString AccountSession::updateAvatar(const QByteArray &png)
{
    if(m_busy)return "请等待当前操作完成";
    const int index=indexOf(m_user);
    if(index<0)return "请先登录";
    auto next=m_rows;
    auto row=next.at(index).toObject();
    if(png.isEmpty())row.remove("avatarPng");
    else row["avatarPng"]=QString::fromLatin1(png.toBase64());
    next[index]=row;
    const auto error=persist(next);
    if(error.isEmpty()){
        emit audit(m_user,png.isEmpty()?"恢复默认头像":"更换头像");
        emit changed();
    }
    return error;
}

QVariantList AccountSession::accounts() const
{
    QVariantList list;
    if(administrator()) for(const auto item:m_rows){
        const auto row=item.toObject();
        list.append(QVariantMap{{"name",row["name"].toString()},{"role",row["role"].toString()},{"enabled",row["enabled"].toBool()}});
    }
    return list;
}

QString AccountSession::persist(const QJsonArray &rows)
{
    return persist(rows,m_recent);
}

QString AccountSession::persist(const QJsonArray &rows,const QStringList &recent)
{
    QDir().mkpath(QFileInfo(m_path).absolutePath());
    QSaveFile file(m_path);
    const auto data=QJsonDocument(QJsonObject{{"version",1},{"accounts",rows},
        {"recentUsers",QJsonArray::fromStringList(recent)}}).toJson();
    if(!file.open(QIODevice::WriteOnly) || file.write(data)!=data.size() || !file.commit())
        return "账号保存失败，请检查本机目录权限";
    const bool changedCredentials=m_rows!=rows;
    m_rows=rows;
    m_recent=recent;
    if (changedCredentials) emit credentialsChanged();
    m_legacyHistory=false;
    return {};
}

std::function<QVariantMap()> AccountSession::remoteLogin(const QString &name,const QString &password) const
{
    const int i=indexOf(name);
    const auto row=i<0 || !m_problem.isEmpty() ? QJsonObject{} : m_rows.at(i).toObject();
    return [row,password]()->QVariantMap {
        if (!matches(password,row) || !row["enabled"].toBool()) return {};
        return {{"actor",row["name"].toString()},{"role",row["role"].toString()}};
    };
}

void AccountSession::logout()
{
    ++m_generation;
    if(!m_user.isEmpty())emit audit(m_user,"退出登录");
    m_role.clear();
    m_user.clear();
    emit changed();
}

void AccountSession::setup(QString name,QString password){submit("创建管理员",name,password,"管理员");}
void AccountSession::login(QString name,QString password){submit("登录",name,password);}
void AccountSession::changePassword(QString current,QString password){submit("修改密码",m_user,password,m_role,true,current);}
void AccountSession::generateRecoveryCode(QString current){submit("生成恢复码",m_user,{},m_role,true,current);}
void AccountSession::recoverPassword(QString name,QString code,QString password)
{
    submit("恢复码重置密码",name,password,{},true,code);
}
void AccountSession::saveAccount(QString name,QString role,QString password,bool enabled,bool creating)
{
    submit(creating?"新建账号":"编辑账号",name,password,role,enabled);
}
void AccountSession::removeAccount(QString name){submit("删除账号",name,{});}

void AccountSession::submit(QString action,QString name,QString password,QString role,bool enabled,QString current)
{
    if(m_busy)return;
    if(!m_problem.isEmpty()){emit result(m_problem);return;}
    name=name.trimmed().normalized(QString::NormalizationForm_C);
    const bool first=action=="创建管理员", login=action=="登录", self=action=="修改密码";
    const bool create=first || action=="新建账号", remove=action=="删除账号";
    const bool issue=action=="生成恢复码", recover=action=="恢复码重置密码";
    const bool verifying=login || self || issue || recover;
    const bool allowed = first ? !configured() && !QFile::exists(m_path)
                       : (login || recover) ? configured() && m_user.isEmpty()
                       : (self || issue) ? !m_user.isEmpty()
                       : administrator();
    if(!allowed){
        emit result("当前账号无权执行此操作");return;
    }
    if(!validName(name)){emit result("账号限 1 至 32 位，可用中文、字母、数字、点、下划线和短横线");return;}
    const int index=indexOf(name);
    if(create && index>=0){emit result("账号已存在");return;}
    if(!login && !recover && !create && index<0){emit result("账号不存在");return;}
    const auto old=index>=0 ? m_rows.at(index).toObject() : QJsonObject{};
    if(index>=0)name=old["name"].toString();
    if(!verifying && name==m_user){emit result("不能修改当前管理员，请使用修改密码");return;}
    if(!remove && !verifying && !roles.contains(role)){emit result("请选择有效角色");return;}
    if(!remove && !login && (create || self || recover || !password.isEmpty()) && password.trimmed().size()<8){
        emit result("新密码至少 8 个字符");return;
    }
    if(recover && (current.trimmed().isEmpty() || current.size()>256)){emit result("请输入有效的恢复码");return;}
    if((login && password.isEmpty()) || ((self || issue) && current.isEmpty()) || password.size()>256 || current.size()>256){
        emit result("请输入有效密码，最长 256 个字符");return;
    }
    if(verifying && m_cooldown.isValid() && m_cooldown.elapsed()<30000){
        emit result("尝试次数过多，请稍后再试");return;
    }
    m_busy=true;
    emit changed();
    const auto generation=m_generation;
    auto *worker=new QFutureWatcher<Result>(this);
    connect(worker,&QFutureWatcher<Result>::finished,this,[=]{
        const auto r=worker->result();
        worker->deleteLater();
        m_busy=false;
        if(generation!=m_generation){emit changed();return;}
        QString error=r.error;
        if(r.failedLogin && ++m_failures>=5){m_cooldown.start();m_failures=0;error="连续验证失败，请 30 秒后重试";}
        if(error.isEmpty() && login){
            // History is optional. Read-only storage must not prevent a valid login.
            auto recent=m_recent;
            recent.removeAll(name);
            recent.prepend(name);
            if((m_legacyHistory || recent!=m_recent) && !persist(m_rows,recent).isEmpty())m_recent=recent;
        }else if(error.isEmpty()){
            auto next=m_rows;
            auto recent=m_recent;
            if(first)recent.prepend(name);
            if(remove)recent.removeAll(name);
            if(remove)next.removeAt(index);
            else if(create)next.append(r.row);
            else next[index]=r.row;
            error=persist(next,recent);
        }
        if(error.isEmpty()){
            if(login || first){m_user=name;m_role=r.row["role"].toString();}
            if(verifying)m_failures=0;
            QString detail=action+" · "+name;
            if(!verifying && !remove)detail+=" · "+role+(enabled?"":" · 已停用");
            emit audit(recover ? name : m_user,detail);
            if(!r.recoveryCode.isEmpty())emit recoveryCodeIssued(r.recoveryCode);
        }else if(r.failedLogin)emit audit(m_user.isEmpty()?"未登录":m_user,"身份验证失败");
        emit changed();
        emit result(error);
    });
    worker->setFuture(QtConcurrent::run([=]() -> Result {
        if(login){
            const bool ok=matches(password,old);
            if(!ok || !old["enabled"].toBool())return {"账号或密码错误，或账号已停用",{},true};
            return {{},old};
        }
        if((self || issue) && !matches(current,old))return {"当前密码不正确",{},true};
        if(recover){
            const bool ok=matches(normalizedCode(current),old["recovery"].toObject());
            if(!ok || !old["enabled"].toBool())return {"账号或恢复码无效，或账号已停用",{},true};
        }
        if(remove)return {};
        auto row=old;
        if(!verifying){
            if(!enabled || role!=old["role"].toString() || !password.isEmpty())row.remove("recovery");
            row["name"]=name; row["role"]=role; row["enabled"]=enabled;
        }
        if(!password.isEmpty() && !setSecret(row,password))return {"密码生成失败",{}};
        // Replace the verifier in the same atomic save as the password. Administrators
        // editing other accounts cannot obtain recovery codes for those accounts.
        QString code;
        if(first || issue || recover || (self && old.contains("recovery"))){
            code=QString::fromLatin1(randomBytes().toHex().toUpper());
            QJsonObject verifier;
            if(!setSecret(verifier,code))return {"恢复码生成失败",{}};
            row["recovery"]=verifier;
            for(int i=code.size()-4;i>0;i-=4)code.insert(i,'-');
        }
        return {{},row,false,code};
    }));
}
