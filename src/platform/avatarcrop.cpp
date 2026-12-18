#include "avatarcrop.h"
#include <QBuffer>
#include <QColorSpace>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QImageReader>
#include <QPainter>
#include <QPainterPath>
#include <QtConcurrent/QtConcurrentRun>

namespace {
struct Photo { QImage image; QString error; };

Photo readPhoto(const QUrl &url)
{
    const QFileInfo file(url.toLocalFile());
    if(!url.isLocalFile() || !file.isFile() || !file.isReadable())
        return {{},"无法打开图片，请重新选择本机文件"};
    QImageReader reader(file.absoluteFilePath());
    reader.setAutoTransform(true);
    reader.setDecideFormatFromContent(true);
    const auto format=reader.format();
    if(format!="png" && format!="jpeg" && format!="bmp" && format!="webp")
        return {{},"请选择 PNG、JPG、WebP 或 BMP 图片"};
    const auto size=reader.size();
    if(!size.isValid() || size.isEmpty())return {{},"无法读取图片尺寸"};
    if(qint64(size.width())*size.height()>64000000)
        return {{},"图片超过 6400 万像素，请缩小后再试"};
    if(qMax(size.width(),size.height())>2048)
        reader.setScaledSize(size.scaled(2048,2048,Qt::KeepAspectRatio).expandedTo(QSize(1,1)));
    auto image=reader.read();
    if(image.isNull())return {{},"图片解码失败，请换一张图片"};
    if(image.colorSpace().isValid())image.convertToColorSpace(QColorSpace::SRgb);
    return {image,{}};
}
}

void AvatarCrop::load(const QUrl &url)
{
    clear();
    m_loading=true;
    emit changed();
    const int generation=m_generation;
    auto *worker=new QFutureWatcher<Photo>(this);
    connect(worker,&QFutureWatcher<Photo>::finished,this,[this,worker,generation]{
        worker->deleteLater();
        if(generation!=m_generation)return;
        const auto photo=worker->result();
        m_loading=false;
        m_error=photo.error;
        m_image=photo.image;
        m_center=QPointF(m_image.width()/2.0,m_image.height()/2.0);
        update();
        emit changed();
    });
    worker->setFuture(QtConcurrent::run([url]{return readPhoto(url);}));
}

void AvatarCrop::clear()
{
    ++m_generation;
    m_loading=false;
    m_image={};
    m_error.clear();
    setZoom(1);
    update();
    emit changed();
}

qreal AvatarCrop::cropSize() const
{
    return qMin(m_image.width(),m_image.height())/m_zoom;
}

void AvatarCrop::setZoom(qreal value)
{
    value=qBound(1.0,value,4.0);
    if(m_zoom==value)return;
    m_zoom=value;
    moveBy(0,0);
    emit zoomChanged();
}

void AvatarCrop::moveBy(qreal dx,qreal dy)
{
    const qreal edge=qMin(width(),height());
    if(!ready() || edge<=0)return;
    const qreal half=cropSize()/2;
    const qreal scale=cropSize()/edge;
    m_center.setX(qBound(half,m_center.x()-dx*scale,m_image.width()-half));
    m_center.setY(qBound(half,m_center.y()-dy*scale,m_image.height()-half));
    update();
}

void AvatarCrop::draw(QPainter &painter,qreal edge) const
{
    const qreal size=cropSize();
    const QRectF source(m_center-QPointF(size/2,size/2),QSizeF(size,size));
    const QRectF target(0,0,edge,edge);
    painter.setRenderHints(QPainter::Antialiasing|QPainter::SmoothPixmapTransform);
    QPainterPath circle;
    circle.addEllipse(target);
    painter.setClipPath(circle);
    painter.drawImage(target,m_image,source);
}

void AvatarCrop::paint(QPainter *painter)
{
    if(ready())draw(*painter,qMin(width(),height()));
}

QString AvatarCrop::save(AccountSession *session) const
{
    if(!session || !ready())return "请先选择头像";
    QImage thumbnail(160,160,QImage::Format_ARGB32_Premultiplied);
    thumbnail.fill(Qt::transparent);
    QPainter painter(&thumbnail);
    draw(painter,thumbnail.width());
    painter.end();
    QBuffer buffer;
    if(!buffer.open(QIODevice::WriteOnly) || !thumbnail.save(&buffer,"PNG"))
        return "头像生成失败，请重新选择图片";
    return session->updateAvatar(buffer.data());
}
