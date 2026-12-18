#pragma once

#include "accountsession.h"
#include <QImage>
#include <QQuickPaintedItem>

// The preview and saved thumbnail share one source-space crop.
class AvatarCrop : public QQuickPaintedItem
{
    Q_OBJECT
    Q_PROPERTY(bool ready READ ready NOTIFY changed)
    Q_PROPERTY(bool loading READ loading NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
    Q_PROPERTY(qreal zoom READ zoom WRITE setZoom NOTIFY zoomChanged)
public:
    using QQuickPaintedItem::QQuickPaintedItem;
    bool ready() const { return !m_image.isNull(); }
    bool loading() const { return m_loading; }
    QString error() const { return m_error; }
    qreal zoom() const { return m_zoom; }
    void setZoom(qreal value);
    void paint(QPainter *painter) override;
    Q_INVOKABLE void load(const QUrl &url);
    Q_INVOKABLE void clear();
    Q_INVOKABLE void moveBy(qreal dx,qreal dy);
    Q_INVOKABLE QString save(AccountSession *session) const;
signals:
    void changed();
    void zoomChanged();
private:
    void draw(QPainter &painter,qreal edge) const;
    qreal cropSize() const;
    QImage m_image;
    QPointF m_center;
    qreal m_zoom=1;
    bool m_loading=false;
    int m_generation=0;
    QString m_error;
};
