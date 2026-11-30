#include "sweep_diagnostic.h"

#include <QDateTime>
#include <QDir>
#include <QStandardPaths>
#include <QtGlobal>
#include <cmath>
#include <cstdio>

namespace {
// Small non-cryptographic fingerprint: only used to locate changed waveform
// data in the log, never for equality/classification (which is byte-exact).
quint64 fnv1a64(const QByteArray &data)
{
    quint64 h = 14695981039346656037ULL;
    for (char c : data) {
        h ^= static_cast<unsigned char>(c);
        h *= 1099511628211ULL;
    }
    return h;
}

QString csvSafe(QString s)
{
    s.replace(';', ',');
    s.replace('\r', ' ');
    s.replace('\n', ' ');
    return s;
}
}

Ds2SweepDiagnostic::Ds2SweepDiagnostic()
{
    enabled_ = qgetenv("DSREMOTE_SWEEP_DIAG").trimmed() == "1";
    if(enabled_) clock_.start();
}

Ds2SweepDiagnostic::~Ds2SweepDiagnostic()
{
    if(file_.isOpen()) {
        file_.flush();
        file_.close();
    }
}

void Ds2SweepDiagnostic::clearBaseline()
{
    previous_[0].clear();
    previous_[1].clear();
    previousValid_[0] = false;
    previousValid_[1] = false;
    previousTimebase_ = 0.0;
    previousResetMs_ = -1;
}

void Ds2SweepDiagnostic::reset()
{
    if(!enabled_) return;
    clearBaseline();
    if(file_.isOpen()) {
        const int emptyCount[2] = {0, 0};
        const QByteArray emptyData[2];
        writeRow("RECONNECT", "", "", 0.0, -1, emptyCount, emptyData);
    }
}

bool Ds2SweepDiagnostic::openIfNeeded()
{
    if(!enabled_ || fileFailed_) return false;
    if(file_.isOpen()) return true;

    // GenericDataLocation is %LOCALAPPDATA% on Windows. Do not write into
    // the executable directory (which may be read-only after installation).
    QString base = QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation);
    if(base.isEmpty()) base = QDir::homePath();
    QDir folder(base);
    if(!folder.mkpath("DSRemote/logs")) {
        fileFailed_ = true;
        std::fprintf(stderr, "DS2302 SWEEP-DIAG: cannot create log directory\n");
        return false;
    }
    const QString path = folder.filePath("DSRemote/logs/dsremote_sweep_diag_" +
        QDateTime::currentDateTime().toString("yyyyMMdd_HHmmss_zzz") + ".csv");
    file_.setFileName(path);
    if(!file_.open(QIODevice::WriteOnly | QIODevice::Text)) {
        fileFailed_ = true;
        const QByteArray pathBytes = path.toLocal8Bit();
        std::fprintf(stderr, "DS2302 SWEEP-DIAG: cannot open %s\n", pathBytes.constData());
        return false;
    }
    file_.write("utc;elapsed_ms;poll;event;ch1_state;ch2_state;timebase_s_div;trigger;"
                "ch1_points;ch2_points;ch1_hash;ch2_hash;reset_interval_ms;detail\n");
    file_.flush();
    const QByteArray pathBytes = path.toLocal8Bit();
    std::fprintf(stderr, "DS2302 SWEEP-DIAG ON: %s\n", pathBytes.constData());
    std::fflush(stderr);
    return true;
}

QString Ds2SweepDiagnostic::hash(const QByteArray &data)
{
    if(data.isEmpty()) return QString();
    return QString::number(fnv1a64(data), 16).rightJustified(16, '0');
}

QString Ds2SweepDiagnostic::classify(const QByteArray &oldData,
                                    const QByteArray &newData)
{
    if(newData == oldData) return "UNCHANGED";
    if(newData.size() > oldData.size()) {
        return newData.startsWith(oldData) ? "GROWING" : "GROW_CHANGED";
    }
    if(newData.size() < oldData.size()) return "LENGTH_RESET";
    return "CONTENT_CHANGED"; // Not automatically a different acquisition.
}

void Ds2SweepDiagnostic::writeRow(const QString &event, const QString &ch1Event,
                                  const QString &ch2Event, double secondsPerDiv,
                                  int triggerStatus, const int pointCount[2],
                                  const QByteArray rawData[2], const QString &detail)
{
    if(!openIfNeeded()) return;
    const qint64 now = clock_.elapsed();
    QString resetInterval;
    // The interval is calculated only for a detected length rollback, not for
    // content changes, because the instrument does not provide a sweep ID.
    if(event == "LENGTH_RESET") {
        if(previousResetMs_ >= 0) resetInterval = QString::number(now - previousResetMs_);
        previousResetMs_ = now;
    }
    const QString line =
        QDateTime::currentDateTimeUtc().toString("yyyy-MM-ddTHH:mm:ss.zzz'Z'") + ';' +
        QString::number(now) + ';' + QString::number(pollNumber_) + ';' +
        event + ';' + ch1Event + ';' + ch2Event + ';' +
        QString::number(secondsPerDiv, 'g', 12) + ';' +
        QString::number(triggerStatus) + ';' +
        QString::number(pointCount[0]) + ';' + QString::number(pointCount[1]) + ';' +
        hash(rawData[0]) + ';' + hash(rawData[1]) + ';' + resetInterval + ';' +
        csvSafe(detail) + '\n';
    file_.write(line.toUtf8());
    file_.flush(); // Small event-only log; safe when the application exits unexpectedly.
    lastWrittenMs_ = now;
}

void Ds2SweepDiagnostic::observe(double secondsPerDiv, int triggerStatus,
                                 const int pointCount[2], const QByteArray rawData[2],
                                 const bool channelEnabled[2])
{
    if(!enabled_) return;
    ++pollNumber_;
    if(!channelEnabled[0] && !channelEnabled[1]) return;

    if(!std::isfinite(secondsPerDiv) || secondsPerDiv <= 0.0) secondsPerDiv = 0.0;
    if(previousTimebase_ != secondsPerDiv) {
        clearBaseline();
        previousTimebase_ = secondsPerDiv;
        writeRow("TIMEBASE_BASELINE", "", "", secondsPerDiv, triggerStatus,
                 pointCount, rawData);
    }

    QString state[2];
    bool reset = false;
    bool growth = false;
    bool changed = false;
    bool initial = false;
    for(int i=0; i<2; ++i) {
        if(!channelEnabled[i]) {
            state[i] = "OFF";
            previousValid_[i] = false;
            previous_[i].clear();
            continue;
        }
        if(pointCount[i] < 32 || rawData[i].size() != pointCount[i]) {
            state[i] = "NO_DATA";
            changed = true;
            previousValid_[i] = false;
            previous_[i].clear();
            continue;
        }
        if(!previousValid_[i]) {
            state[i] = "BASELINE";
            initial = true;
        } else {
            state[i] = classify(previous_[i], rawData[i]);
            reset |= (state[i] == "LENGTH_RESET");
            growth |= (state[i] == "GROWING");
            changed |= (state[i] != "UNCHANGED");
        }
        previous_[i] = rawData[i];
        previousValid_[i] = true;
    }

    QString event;
    if(channelEnabled[0] && channelEnabled[1] &&
       pointCount[0] != pointCount[1]) event = "CHANNEL_LENGTH_DIFFERENCE";
    else if(reset) event = "LENGTH_RESET";
    else if(initial) event = "BASELINE";
    else if(growth) event = "GROWING";
    else if(changed) event = "DATA_CHANGED";
    else if(clock_.elapsed() - lastWrittenMs_ >= 1000) event = "HEARTBEAT";
    else return;  // Unchanged polls are deliberately aggregated.

    QString detail;
    if(event == "LENGTH_RESET")
        detail = "Length rollback, possible new slow sweep; not a confirmed sweep ID";
    else if(event == "CHANNEL_LENGTH_DIFFERENCE")
        detail = "CH1/CH2 block lengths differ (asynchronous reads)";
    writeRow(event, state[0], state[1], secondsPerDiv, triggerStatus,
             pointCount, rawData, detail);
}

void Ds2SweepDiagnostic::recoveredBlock()
{
    if(!enabled_) return;
    const int points[2] = {0, 0};
    const QByteArray data[2];
    writeRow("RECOVERED_BLOCK_SKIPPED", "", "", previousTimebase_, -1, points, data);
}

void Ds2SweepDiagnostic::readError(int sourceLine)
{
    if(!enabled_) return;
    const int points[2] = {0, 0};
    const QByteArray data[2];
    writeRow("READ_ERROR", "", "", previousTimebase_, -1, points, data,
             QString("screen_thread.cpp:%1").arg(sourceLine));
}
