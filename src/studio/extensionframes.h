#pragma once

#include <QIODevice>
#include <utility>

// One newline-delimited UTF-8 stream per host. Never rescan the growing prefix
// of a partial packet or hand a truncated prefix to the JSON decoder.
class ExtensionFrames
{
public:
    static constexpr qsizetype limit = 16 * 1024 * 1024; // includes the newline
    enum Result { Waiting, Ready, Oversize };

    Result read(QIODevice &source, QByteArray &line)
    {
        for (;;) {
            if (m_pos == m_chunk.size()) {
                if (!source.bytesAvailable()) return Waiting;
                m_chunk = source.read(64 * 1024);
                m_pos = 0;
                if (m_chunk.isEmpty()) return Waiting;
            }
            const auto end = m_chunk.indexOf('\n', m_pos);
            const auto length = (end < 0 ? m_chunk.size() : end + 1) - m_pos;
            const auto remaining = limit - m_partial.size();
            if (length > remaining || (length == remaining && end < 0)) return Oversize;
            m_partial.append(m_chunk.constData() + m_pos, length);
            m_pos += length;
            if (end >= 0) {
                line = std::exchange(m_partial, {});
                return Ready;
            }
        }
    }

    qsizetype buffered() const { return m_partial.size() + m_chunk.size() - m_pos; }

private:
    QByteArray m_partial, m_chunk;
    qsizetype m_pos = 0;
};
