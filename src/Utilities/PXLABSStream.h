// PXLABS integration — additive file, do not modify existing QGC code
//
// PXLABSStream: one long-running pxlabs_cli process whose stdout is delivered
// line by line (NDJSON). Used for display-only streams (rover-map live) that
// must NOT occupy the one-at-a-time PXLABSCommandBus queue.
// Owned by C++ (parented to PXLABSApi); QML calls stop() when done.

#pragma once

#include <QObject>
#include <QProcess>
#include <QStringList>

class PXLABSStream : public QObject
{
    Q_OBJECT

    Q_PROPERTY(bool running READ running NOTIFY runningChanged)

public:
    // keepStdin: leave the process stdin open so QML can send() lines (nav-watch heartbeat).
    PXLABSStream(const QString& program, const QStringList& arguments, QObject* parent = nullptr,
                 bool keepStdin = false);
    ~PXLABSStream() override;

    bool running() const { return _process && _process->state() != QProcess::NotRunning; }

    Q_INVOKABLE void stop();
    // End the process as if the connection was lost: finished() is sent, so the owner connects again.
    void drop() { if (running()) _process->kill(); }
    // Write one line to the process stdin (only with keepStdin). Ignored when not running.
    Q_INVOKABLE void send(const QString& text);

signals:
    void line(const QString& text);                         // one stdout line, no newline
    void finished(int exitCode, const QString& errorText);  // process ended (or failed to start)
    void runningChanged();

private:
    void _onStdOut();
    void _onFinished(int exitCode, QProcess::ExitStatus status);
    void _scheduleDelete();

    QProcess*  _process = nullptr;
    QByteArray _buffer;
    QByteArray _stderrTail;
    bool       _stopping = false;
    bool       _done     = false;
    bool       _deleteScheduled = false;
    bool       _keepStdin = false;
    QByteArray _pendingLine;   // newest line sent before the process was running (Codex R14C-2)
};
