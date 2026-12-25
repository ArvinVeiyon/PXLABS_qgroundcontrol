// PXLABS integration — additive file, do not modify existing QGC code

#include "PXLABSStream.h"
#include "PXLABSChildProcess.h"

#include <QTimer>

static constexpr int kMaxBufferBytes = 1 << 20;   // drop a runaway line instead of growing forever

PXLABSStream::PXLABSStream(const QString& program, const QStringList& arguments, QObject* parent, bool keepStdin)
    : QObject(parent)
    , _process(new QProcess(this))
    , _keepStdin(keepStdin)
{
    connect(_process, &QProcess::readyReadStandardOutput, this, &PXLABSStream::_onStdOut);
    connect(_process, &QProcess::readyReadStandardError, this, [this]() {
        _stderrTail += _process->readAllStandardError();
        if (_stderrTail.size() > 4096) {
            _stderrTail = _stderrTail.right(4096);
        }
    });
    connect(_process, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
            this, &PXLABSStream::_onFinished);
    connect(_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart && !_done) {
            _done = true;
            emit runningChanged();
            emit finished(-1, QStringLiteral("Failed to start — check CLI path in PXLABS Settings."));
            _scheduleDelete();
        }
    });
    connect(_process, &QProcess::stateChanged, this, &PXLABSStream::runningChanged);
    connect(_process, &QProcess::started, this, [this]() {
        if (_keepStdin && !_stopping && !_pendingLine.isEmpty()) {
            _process->write(_pendingLine);
        }
        _pendingLine.clear();
    });

    pxlabsInheritOnlyStdio(_process);
    _process->setProgram(program);
    _process->setArguments(arguments);
    // Start on the next event-loop turn so QML can connect its handlers first.
    QTimer::singleShot(0, this, [this]() {
        if (_stopping) return;
        _process->start();
        if (!_keepStdin) _process->closeWriteChannel();
    });
}

PXLABSStream::~PXLABSStream()
{
    QObject::disconnect(_process, nullptr, this, nullptr);
    if (_process->state() != QProcess::NotRunning) {
        _process->kill();
        _process->waitForFinished(2000);
    }
}

void PXLABSStream::stop()
{
    if (_stopping) {
        return;
    }
    _stopping = true;
    if (_process->state() != QProcess::NotRunning) {
        // Killing the CLI closes its SSH session; rover-map live ends on SSH close.
        _process->kill();
    } else if (!_done) {
        // Never started yet: make sure it does not start later.
        QTimer::singleShot(0, this, [this]() { if (_process->state() != QProcess::NotRunning) _process->kill(); });
    }
    // Reap shortly after; QML must not use the object after stop().
    _scheduleDelete();
}

void PXLABSStream::send(const QString& text)
{
    if (!_keepStdin || _stopping || _done) {
        return;
    }
    QByteArray data = text.toUtf8();
    data.replace('\n', ' ');
    data.append('\n');
    if (_process->state() != QProcess::Running) {
        _pendingLine = data;        // keep only the newest; written once the process runs
        return;
    }
    _process->write(data);
}

void PXLABSStream::_scheduleDelete()
{
    if (_deleteScheduled) {
        return;
    }
    _deleteScheduled = true;
    // Linger so QML handlers running inside finished() / stop() still see a live object.
    QTimer::singleShot(3000, this, &QObject::deleteLater);
}

void PXLABSStream::_onStdOut()
{
    _buffer += _process->readAllStandardOutput();
    int nl;
    while ((nl = _buffer.indexOf('\n')) >= 0) {
        const QByteArray one = _buffer.left(nl).trimmed();
        _buffer.remove(0, nl + 1);
        if (!one.isEmpty() && !_stopping) {
            emit line(QString::fromUtf8(one));
        }
    }
    if (_buffer.size() > kMaxBufferBytes) {
        _buffer.clear();
    }
}

void PXLABSStream::_onFinished(int exitCode, QProcess::ExitStatus status)
{
    _onStdOut();
    if (!_buffer.trimmed().isEmpty() && !_stopping) {
        emit line(QString::fromUtf8(_buffer.trimmed()));
    }
    _buffer.clear();
    if (_done) {
        return;
    }
    _done = true;
    QString err;
    if (_stopping) {
        err.clear();
    } else if (status != QProcess::NormalExit) {
        err = QStringLiteral("Stream process crashed or was killed.");
    } else if (exitCode != 0) {
        err = QStringLiteral("Stream ended (exit %1). %2").arg(exitCode).arg(QString::fromUtf8(_stderrTail).trimmed().right(300));
    }
    emit finished(_stopping ? 0 : (status == QProcess::NormalExit ? exitCode : -1), err);
    _scheduleDelete();   // every terminal path reaps the object (Codex R2-6)
}
