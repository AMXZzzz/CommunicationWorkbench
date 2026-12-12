#include "wallpapercatalog.h"

#include <QColorSpace>
#include <QDateTime>
#include <QDir>
#include <QImageReader>
#include <QtConcurrentRun>
#include <algorithm>
#include <array>
#include <cmath>
#include <utility>

namespace {
struct HueBin {
    double weight = 0, red = 0, green = 0, blue = 0;
};

QVariantMap samplePicture(const QFileInfo &file, quint64 revision)
{
    QImageReader reader(file.absoluteFilePath());
    reader.setAutoTransform(true);
    constexpr int edge = 64;
    const QSize size = reader.size();
    if (size.width() > edge || size.height() > edge)
        reader.setScaledSize(size.scaled(edge, edge, Qt::KeepAspectRatio).expandedTo(QSize(1, 1)));
    QImage image = reader.read();
    if (image.isNull()) return {};
    if (image.colorSpace().isValid())
        image.convertToColorSpace(QColorSpace::SRgb);
    image = image.convertToFormat(QImage::Format_ARGB32);

    static const auto linear = [] {
        std::array<double, 256> values{};
        for (int i = 0; i < 256; ++i) {
            const double v = i / 255.0;
            values[i] = v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4);
        }
        return values;
    }();
    double luminance = 0, coverage = 0;
    std::array<HueBin, 12> hues{};
    for (int y = 0; y < image.height(); ++y) {
        const auto *row = reinterpret_cast<const QRgb *>(image.constScanLine(y));
        for (int x = 0; x < image.width(); ++x) {
            const QRgb p = row[x];
            const int a = qAlpha(p), r = qRed(p), g = qGreen(p), b = qBlue(p);
            if (!a) continue;
            coverage += a;
            luminance += a * (0.2126 * linear[r] + 0.7152 * linear[g] + 0.0722 * linear[b]);
            const int chroma = std::max({r, g, b}) - std::min({r, g, b});
            if (chroma < 6) continue;
            auto &bin = hues[((QColor(r, g, b).hue() + 15) / 30) % hues.size()];
            const double weight = a * chroma;
            bin.weight += weight;
            bin.red += weight * r;
            bin.green += weight * g;
            bin.blue += weight * b;
        }
    }
    if (coverage == 0) return {};
    const auto &dominant = *std::max_element(hues.begin(), hues.end(),
        [](const HueBin &a, const HueBin &b) { return a.weight < b.weight; });
    const QColor tint = dominant.weight
        ? QColor(qRound(dominant.red / dominant.weight), qRound(dominant.green / dominant.weight),
                 qRound(dominant.blue / dominant.weight))
        : QColor("#759bc7");
    QUrl url = QUrl::fromLocalFile(file.absoluteFilePath());
    // Replacing a file must also invalidate Qt Quick's image cache.
    url.setQuery(QStringLiteral("v=%1-%2").arg(file.lastModified().toMSecsSinceEpoch()).arg(revision));
    return {{"id", QStringLiteral("local:") + file.fileName()}, {"name", file.completeBaseName()},
            {"wallpaper", url.toString(QUrl::FullyEncoded)}, {"localWallpaper", true},
            {"imageDark", luminance / coverage < 0.32}, {"hue", tint.hslHueF()}};
}
}

WallpaperCatalog::WallpaperCatalog(const QString &directory, QObject *parent)
    : QObject(parent), m_directory(QDir(directory).absolutePath())
{
    m_debounce.setSingleShot(true);
    m_debounce.setInterval(180);
    connect(&m_debounce, &QTimer::timeout, this, &WallpaperCatalog::scan);
    connect(&m_files, &QFileSystemWatcher::directoryChanged, this, [this] { m_debounce.start(); });
    connect(&m_files, &QFileSystemWatcher::fileChanged, this, [this](const QString &path) {
        m_modified.insert(path);
        m_debounce.start();
    });
    connect(&m_job, &QFutureWatcher<Entries>::finished, this, [this] {
        m_cache = m_job.result();
        m_busy = false;
        if (std::exchange(m_pending, false)) scan();
        else if (!m_debounce.isActive()) publish();
    });
    m_files.addPath(m_directory);
    scan();
}

void WallpaperCatalog::scan()
{
    if (m_busy) { m_pending = true; return; }
    const auto files = QDir(m_directory).entryInfoList({"*.jpg", "*.jpeg", "*.png", "*.webp", "*.bmp"}, QDir::Files);
    const QStringList watched = m_files.files();
    for (const auto &file : files) {
        const QString path = file.absoluteFilePath();
        if (!watched.contains(path)) {
            m_modified.insert(path);
            m_files.addPath(path);
        }
    }
    if (files.isEmpty()) {
        m_cache.clear();
        m_modified.clear();
        publish();
        return;
    }
    m_busy = true;
    m_job.setFuture(QtConcurrent::run([files, previous = m_cache, dirty = std::exchange(m_modified, {}),
                                       revision = ++m_revision] {
        Entries next;
        for (const auto &file : files) {
            const QString path = file.absoluteFilePath();
            const qint64 size = file.size(), modified = file.lastModified().toMSecsSinceEpoch();
            const auto old = previous.constFind(path);
            if (old != previous.cend() && old->size == size && old->modified == modified && !dirty.contains(path))
                next.insert(path, *old);
            else
                next.insert(path, {size, modified, samplePicture(file, revision)});
        }
        return next;
    }));
}

void WallpaperCatalog::publish()
{
    QVariantList pictures;
    for (const auto &entry : std::as_const(m_cache))
        if (!entry.picture.isEmpty()) pictures.append(entry.picture);
    if (m_pictures != pictures) {
        m_pictures = std::move(pictures);
        emit picturesChanged();
    }
    if (!m_ready) { m_ready = true; emit initialScanFinished(); }
}
