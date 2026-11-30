#ifndef DSREMOTE_SWEEP_DIAGNOSTIC_H
#define DSREMOTE_SWEEP_DIAGNOSTIC_H

#include <QByteArray>
#include <QElapsedTimer>
#include <QFile>
#include <QString>

// Passive, optional DS2000 LAN waveform diagnostics. No device I/O and
// no interaction with the displayed waveforms.
// Activate before starting DSRemote: set DSREMOTE_SWEEP_DIAG=1
class Ds2SweepDiagnostic
{
public:
    Ds2SweepDiagnostic();
    ~Ds2SweepDiagnostic();

    bool enabled() const { return enabled_; }
    void reset();
    void observe(double secondsPerDiv, int triggerStatus,
                 const int pointCount[2], const QByteArray rawData[2],
                 const bool channelEnabled[2]);
    void recoveredBlock();
    void readError(int sourceLine);

private:
    bool openIfNeeded();
    void writeRow(const QString &event, const QString &ch1Event,
                  const QString &ch2Event, double secondsPerDiv, int triggerStatus,
                  const int pointCount[2], const QByteArray rawData[2],
                  const QString &detail = QString());
    static QString classify(const QByteArray &oldData, const QByteArray &newData);
    static QString hash(const QByteArray &data);
    void clearBaseline();

    bool enabled_ = false;
    bool fileFailed_ = false;
    QFile file_;
    QElapsedTimer clock_;
    qint64 lastWrittenMs_ = -1;
    qint64 previousResetMs_ = -1;
    double previousTimebase_ = 0.0;
    quint64 pollNumber_ = 0;
    QByteArray previous_[2];
    bool previousValid_[2] = {false, false};
};

#endif
