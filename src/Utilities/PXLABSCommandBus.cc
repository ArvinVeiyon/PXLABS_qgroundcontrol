// PXLABS integration — additive file, do not modify existing QGC code

#include "PXLABSCommandBus.h"

#include <algorithm>
#include <QCoreApplication>
#include <QDir>
#include <QQmlEngine>
#include <QSettings>
#include <QTimer>
#include "MultiVehicleManager.h"
#include "QmlObjectListModel.h"
#include "Vehicle.h"
#include "VehicleLinkManager.h"

namespace {
enum class Permission { Allow, ConfirmRecovery, Deny };

bool radioWrite(const QStringList& args)
{
    return (args.value(0) == "wfb-config" &&
            QStringList{"set", "set-both", "restore-default", "radio-set", "mode-switch"}.contains(args.value(1))) ||
           (args.value(0) == "relay" && args.value(1) == "wfb" &&
            QStringList{"switch", "set-nics"}.contains(args.value(2)));
}

// Mapping reads (status / list) may be killed so a mapping Stop is never stuck behind them.
bool mapRead(const QStringList& args)
{
    return args.value(0) == "companion" &&
           (args.value(1) == "map-record-status" || args.value(1) == "map-list" ||
            args.value(1) == "map-build-status" || args.value(1) == "map-places-get");
}

bool mapStop(const QStringList& args)
{
    return args.value(0) == "companion" && args.value(1) == "map-record-stop";
}

// Mapping commands use short watchdogs (seconds): a stalled status must not hold the queue.
// The CLI applies its own end-to-end SSH deadline a few seconds earlier.
int mapTimeoutS(const QStringList& args)
{
    if (args.value(0) != "companion") return 0;
    const auto a = args.value(1);
    if (a == "map-record-status") return 25;
    if (a == "map-list")          return 35;
    if (a == "map-record-start") return 55;
    if (a == "map-build-start" || a == "map-build-stop") return 45;
    if (a == "map-build-status") return 25;
    if (a == "map-places-get")   return 25;
    if (a == "map-places-put")   return 30;
    if (a == "map-get")          return 240;  // companion: cold export up to 180 s + file fetch
    if (a == "map-record-stop")  return 85;   // companion: up to 60 s internal (MCAP finalise + bag info)
    return 0;
}

Permission permission(const QStringList& args)
{
    const auto group = args.value(0);
    const auto action = args.value(1);
    if (((group == "relay" || group == "companion") && action == "ssh-terminal") ||
        group == "status" || group == "config" ||
        (group == "services" && action == "refresh") ||
        (group == "wfb-config" && QStringList{"get", "params", "mode-profiles", "radio-get", "nic-info", "check-secondary"}.contains(action)) ||
        (group == "companion" && QStringList{"camera-list", "wifi-temp", "camera-query",
            "camera-apply", "camera-set-alias", "camera-params", "front-switch", "bottom-switch",
            "split-front-bottom", "split-bottom-front", "capture-front", "capture-bottom",
            // Mapping only records sensors (no motion, no radio change) and is done while driving armed in Manual.
            "map-record-start", "map-record-status", "map-record-stop", "map-list",
            // Map build runs on ROZ-NAV2 (CPU only, no motion); map-get only reads a copy of the map.
            "map-build-start", "map-build-status", "map-build-stop", "map-get",
            // Places: a list of names/positions stored next to the map. No motion, no radio.
            "map-places-get", "map-places-put"}.contains(action)) ||
        (group == "relay" && action == "wfb" &&
         QStringList{"refresh", "status", "logs", "view-config", "list-nics"}.contains(args.value(2)))) {
        return Permission::Allow;
    }
    const auto manager = MultiVehicleManager::instance();
    auto* vehicles = manager ? manager->vehicles() : nullptr;
    bool unknown = !vehicles || !vehicles->count();
    for (int i = 0; vehicles && i < vehicles->count(); ++i) {
        auto* vehicle = qobject_cast<Vehicle*>(vehicles->get(i));
        if (vehicle && vehicle->armed()) {
            return Permission::Deny;
        }
        auto* link = vehicle ? vehicle->vehicleLinkManager() : nullptr;
        if (!link || !link->communicationLostEnabled() || link->communicationLost()) {
            unknown = true;
        }
    }
    if (!unknown) {
        return Permission::Allow;
    }
    // Restore Default is the documented repair for a mismatched radio pair, which is
    // exactly when the vehicle link (and so vehicle state) is lost. It stays behind
    // the per-request operator confirmation; a reported armed vehicle still denies it.
    const bool recovery = (group == "services" && (action == "start" || action == "restart")) ||
                          ((group == "companion" || group == "relay") && action == "reboot") ||
                          (group == "wfb-config" && action == "restore-default");
    return recovery ? Permission::ConfirmRecovery : Permission::Deny;
}
} // namespace

bool PXLABSCommandBus::radioActive() const
{
    return _current && radioWrite(_current->args());
}

// Same QSettings keys as PXLABSCommandRunner so both read one configuration.
static constexpr char kCliPathKey[]    = "PXLABS/cliPath";
static constexpr char kPythonPathKey[] = "PXLABS/pythonPath";

// How long a completed request stays alive so QML signal handlers (which run
// synchronously during emit) and any late property reads still see it.
static constexpr int kRequestLingerMs = 2000;

// ---------------------------------------------------------------------------

PXLABSCommandBus::PXLABSCommandBus(QObject* parent)
    : QObject(parent)
    , _process(new QProcess(this))
{
    connect(_process, &QProcess::readyReadStandardOutput, this, &PXLABSCommandBus::_onStdOut);
    connect(_process, &QProcess::readyReadStandardError,  this, &PXLABSCommandBus::_onStdErr);
    connect(_process, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
            this, &PXLABSCommandBus::_onFinished);
    connect(_process, &QProcess::errorOccurred, this, &PXLABSCommandBus::_onError);
}

PXLABSCommandBus::~PXLABSCommandBus()
{
    // Do not dequeue another command during shutdown.
    QObject::disconnect(_process, nullptr, this, nullptr);
    if (_process->state() != QProcess::NotRunning) {
        if (radioActive()) {
            // Normal close is guarded in MainWindow. Never interrupt a paired apply on teardown.
            _process->waitForFinished(-1);
            return;
        }
        _process->kill();
        _process->waitForFinished(2000);
    }
}

// ---------------------------------------------------------------------------
// Settings

QString PXLABSCommandBus::cliPath() const
{
    QSettings s;
    QString defaultPath = QDir(QCoreApplication::applicationDirPath()).filePath("tools/pxlabs_cli.exe");
    return s.value(kCliPathKey, defaultPath).toString();
}

QString PXLABSCommandBus::pythonPath() const
{
    QSettings s;
    return s.value(kPythonPathKey, QStringLiteral("python")).toString();
}

void PXLABSCommandBus::setCliPath(const QString& path)
{
    QSettings s;
    s.setValue(kCliPathKey, path);
    emit cliPathChanged();
}

void PXLABSCommandBus::setPythonPath(const QString& path)
{
    QSettings s;
    s.setValue(kPythonPathKey, path);
    emit pythonPathChanged();
}

// ---------------------------------------------------------------------------
// Enqueue

PXLABSRequest* PXLABSCommandBus::enqueue(const QStringList& args, PXLABSRequest::Priority priority, const QByteArray& input)
{
    // Coalesce duplicate Background polls: if the same poll is already pending
    // (or currently running), reuse it instead of stacking redundant work.
    if (radioWrite(args)) {
        priority = PXLABSRequest::Interactive;
    }
    if (priority == PXLABSRequest::Background) {
        for (PXLABSRequest* r : _queue) {
            if (r->priority() == PXLABSRequest::Background && r->args() == args) {
                return r;
            }
        }
        if (_current && !_suppressCurrentFailure && _current->priority() == PXLABSRequest::Background && _current->args() == args) {
            return _current;
        }
    }

    auto* req = new PXLABSRequest(_nextId++, args, priority, this);
    // C++ owns the request; QML only borrows it. Prevents the JS engine from
    // garbage-collecting or taking ownership of a returned QObject*.
    QQmlEngine::setObjectOwnership(req, QQmlEngine::CppOwnership);

    req->_input = input;
    const bool duplicate = radioWrite(args) && (radioActive() ||
        std::any_of(_queue.cbegin(), _queue.cend(), [](const PXLABSRequest* item) { return radioWrite(item->args()); }));
    if (permission(args) == Permission::Deny || duplicate) {
        QTimer::singleShot(0, req, [req, duplicate]() {
            req->_setComplete(true);
            emit req->failed(duplicate ? QStringLiteral("A radio configuration is already in progress.")
                                       : QStringLiteral("Requires a connected, disarmed vehicle."));
            req->deleteLater();
        });
        return req;
    }
    if (!_current && _queue.isEmpty()) {
        _startRequest(req);
        return req;
    }

    // A mapping Stop goes to the front of the queue and kills a running mapping
    // read (any priority). The killed read completes silently (completeChanged only).
    if (mapStop(args)) {
        // Never ahead of a queued map-record-start: Stop must run after it (Codex R3-1).
        int at = 0;
        for (int i = 0; i < _queue.size(); ++i) {
            if (_queue.at(i)->args().value(0) == "companion" &&
                _queue.at(i)->args().value(1) == "map-record-start") {
                at = i + 1;
            }
        }
        _queue.insert(at, req);
        if (at == 0 && _current && !_suppressCurrentFailure &&
            (mapRead(_current->args()) || _current->priority() == PXLABSRequest::Background)) {
            _suppressCurrentFailure = true;
            _process->kill();
        }
        return req;
    }

    // An Interactive request preempts a running Background poll — kill it now,
    // put ours at the front, and it starts as soon as the kill is reaped.
    if (_current && !_suppressCurrentFailure && priority == PXLABSRequest::Interactive &&
        _current->priority() == PXLABSRequest::Background) {
        _queue.prepend(req);
        _suppressCurrentFailure = true;
        _process->kill();   // _onFinished → _finishCurrent(silent) → _maybeStartNext()
        return req;
    }

    _insertByPriority(req);
    return req;
}

// Insert keeping Interactive ahead of Background, FIFO within each class.
void PXLABSCommandBus::_insertByPriority(PXLABSRequest* req)
{
    for (int i = 0; i < _queue.size(); ++i) {
        if (_queue.at(i)->priority() > req->priority()) {
            _queue.insert(i, req);
            return;
        }
    }
    _queue.append(req);
}

// ---------------------------------------------------------------------------
// Process lifecycle

void PXLABSCommandBus::_startRequest(PXLABSRequest* req)
{
    _current = req;
    req->_setActive(true);

    emit busyChanged();
    _launch(req, false);
}

void PXLABSCommandBus::confirmRecovery(int id, bool allowed)
{
    if (!_current || !_waitingId || id != _waitingId || id != _current->id()) {
        return;
    }
    _waitingId = 0;
    if (allowed) {
        _launch(_current, true);
    } else {
        _finishCurrent(false, QStringLiteral("Recovery cancelled or confirmation expired."));
        _maybeStartNext();
    }
}

void PXLABSCommandBus::_launch(PXLABSRequest* req, bool recoveryConfirmed)
{
    const auto decision = permission(req->args());
    if (decision == Permission::Deny) {
        QTimer::singleShot(0, req, [this]() {
            _finishCurrent(false, QStringLiteral("Vehicle state no longer permits this command."));
            _maybeStartNext();
        });
        return;
    }
    if (decision == Permission::ConfirmRecovery && !recoveryConfirmed) {
        _waitingId = req->id();
        QTimer::singleShot(0, req, [this, req]() {
            if (_waitingId == req->id()) {
                emit recoveryRequested(req->id(), req->args().join(QLatin1Char(' ')));
            }
        });
        QTimer::singleShot(30000, req, [this, req]() { confirmRecovery(req->id(), false); });
        return;
    }

    // If cliPath is a native executable (.exe), run it directly; otherwise
    // invoke via the python interpreter (dev workflow with the .py script).
    // Arguments go through as a QStringList — no shell, no space-splitting.
    const QString cli = cliPath();
    if (cli.endsWith(QLatin1String(".exe"), Qt::CaseInsensitive)) {
        _process->setProgram(cli);
        _process->setArguments(req->args());
    } else {
        QStringList argList;
        argList << cli;
        argList.append(req->args());
        _process->setProgram(pythonPath());
        _process->setArguments(argList);
    }
    _process->start();
    if (!req->_input.isEmpty()) {
        _process->write(req->_input);
        req->_input.fill(0);
        _process->closeWriteChannel();
    }
    const int timeoutIndex = req->args().indexOf(QStringLiteral("--timeout"));
    const int mapS = mapTimeoutS(req->args());
    const int seconds = mapS > 0 ? mapS
                      : timeoutIndex < 0 ? 90 : qBound(60, req->args().value(timeoutIndex + 1).toInt(), 600) + 30;
    QTimer::singleShot(seconds * 1000, req, [this, req]() {
        if (_current == req) {
            if (radioActive()) {
                _markUnknown(req, QStringLiteral("Radio change still running. Keep G-Control open and verify both ends."));
                return; // Keep ownership of the queue until the CLI exits.
            }
            if (req->args().value(1) == "reboot" || req->args().value(1) == "shutdown" ||
                req->args().value(0) == "services") {
                _markUnknown(req, QStringLiteral("Command timed out. Verify remote state before retrying."));
            } else {
                req->_appendOutput(QStringLiteral("Command timed out."));
            }
            _process->kill();
        }
    });
}

void PXLABSCommandBus::_markUnknown(PXLABSRequest* req, const QString& reason)
{
    if (!req->_unknown) {
        req->_unknown = true;
        emit req->outcomeUnknownChanged();
        req->_appendOutput(QStringLiteral("\nOUTCOME UNKNOWN — ") + reason);
        emit outcomeWarning(reason);
    }
}

void PXLABSCommandBus::_finishCurrent(bool ok, const QString& errorText)
{
    if (!_current) {
        return;
    }
    PXLABSRequest* req = _current;
    _current = nullptr;

    const bool suppress = _suppressCurrentFailure;
    _suppressCurrentFailure = false;

    req->_setActive(false);
    req->_setComplete(true);
    if (ok) {
        emit req->succeeded(0);
    } else if (!suppress) {
        emit req->failed(errorText);
    }

    // Let handlers run, then reap the request after a short linger.
    QTimer::singleShot(kRequestLingerMs, req, [req]() { req->deleteLater(); });

    emit busyChanged();
}

void PXLABSCommandBus::_maybeStartNext()
{
    if (_current || _queue.isEmpty()) {
        return;
    }
    _startRequest(_queue.takeFirst());
}

void PXLABSCommandBus::_onFinished(int exitCode, QProcess::ExitStatus status)
{
    // Drain any buffered output before signalling completion.
    if (_current) {
        const QByteArray remainOut = _process->readAllStandardOutput();
        if (!remainOut.isEmpty()) {
            _current->_appendOutput(QString::fromUtf8(remainOut));
        }
        const QByteArray remainErr = _process->readAllStandardError();
        if (!remainErr.isEmpty()) {
            _current->_appendOutput(QString::fromUtf8(remainErr));
        }
    }

    const bool ok = (status == QProcess::NormalExit && exitCode == 0);
    QString err;
    if (status != QProcess::NormalExit) {
        err = QStringLiteral("Process crashed or was killed.");
    } else if (exitCode != 0) {
        err = QStringLiteral("Command failed (exit %1).").arg(exitCode);
    }

    if (!ok && _current && (radioActive() || _current->args().value(1) == "reboot" ||
                             _current->args().value(1) == "shutdown")) {
        _markUnknown(_current, QStringLiteral("Remote state unverified. Check both ends before retrying."));
    }
    if (_current && _current->outcomeUnknown()) {
        err = QStringLiteral("OUTCOME UNKNOWN — verify remote state before retrying.");
    }
    _finishCurrent(ok && _current && !_current->outcomeUnknown(), err);
    _maybeStartNext();
}

void PXLABSCommandBus::_onError(QProcess::ProcessError error)
{
    // QProcess::finished may not fire on FailedToStart, so terminate here too.
    if (error == QProcess::FailedToStart) {
        // QProcess is still unwinding startup. Reusing it inside this signal
        // can invalidate the next process's output and exit notifications.
        QTimer::singleShot(0, this, [this]() {
            _finishCurrent(false, QStringLiteral("Failed to start — check CLI path in PXLABS Settings."));
            _maybeStartNext();
        });
    }
    // Other errors (Crashed/Timedout) arrive alongside finished(); handled there.
}

void PXLABSCommandBus::_onStdOut()
{
    if (_current) {
        _current->_appendOutput(QString::fromUtf8(_process->readAllStandardOutput()));
    }
}

void PXLABSCommandBus::_onStdErr()
{
    if (_current) {
        _current->_appendOutput(QString::fromUtf8(_process->readAllStandardError()));
    }
}
