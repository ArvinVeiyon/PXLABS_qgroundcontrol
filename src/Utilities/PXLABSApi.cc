// PXLABS integration — additive file, do not modify existing QGC code

#include "PXLABSApi.h"

#include <QCoreApplication>
#include <QSet>
#include <QJsonDocument>
#include <QJsonObject>
#include <QQmlEngine>

// ---------------------------------------------------------------------------

PXLABSApi::PXLABSApi(QObject* parent)
    : QObject(parent)
    , _bus(new PXLABSCommandBus(this))
    , _companion(new PXLABSCompanionNode(_bus, this))
    , _relay(new PXLABSRelayNode(_bus, this))
{
    connect(_bus, &PXLABSCommandBus::recoveryRequested, this, &PXLABSApi::recoveryRequested);
    connect(_bus, &PXLABSCommandBus::outcomeWarning, this, &PXLABSApi::outcomeWarning);
    // Re-expose the bus state changes as the facade's own notifications.
    connect(_bus, &PXLABSCommandBus::busyChanged,       this, &PXLABSApi::busyChanged);
    connect(_bus, &PXLABSCommandBus::cliPathChanged,    this, &PXLABSApi::cliPathChanged);
    connect(_bus, &PXLABSCommandBus::pythonPathChanged, this, &PXLABSApi::pythonPathChanged);
}

// ---------------------------------------------------------------------------

PXLABSRequest* PXLABSApi::configSet(const QVariantMap& opts)
{
    // Whitelist of accepted flags — this is the single source of truth for the
    // `config set` argument vocabulary. Anything else in `opts` is ignored.
    static const QSet<QString> kAllowed {
        QStringLiteral("primary-ip"),        QStringLiteral("primary-port"),
        QStringLiteral("secondary-ip"),      QStringLiteral("secondary-port"),
        QStringLiteral("username"),          QStringLiteral("companion-password"),
        QStringLiteral("relay-ip"),          QStringLiteral("relay-ssh-port"),
        QStringLiteral("relay-username"),    QStringLiteral("relay-password"),
        QStringLiteral("station"),
    };

    QStringList args { QStringLiteral("config"), QStringLiteral("set") };
    QJsonObject secrets;
    for (auto it = opts.constBegin(); it != opts.constEnd(); ++it) {
        if (!kAllowed.contains(it.key())) {
            continue;
        }
        const QString value = it.value().toString();
        if (value.isEmpty()) {
            continue;
        }
        if (it.key().endsWith(QStringLiteral("-password"))) {
            secrets.insert(it.key(), value);
            continue;
        }
        args << (QStringLiteral("--") + it.key()) << value;
    }
    if (secrets.isEmpty()) {
        return _bus->enqueue(args);
    }
    args << QStringLiteral("--credentials-stdin");
    return _bus->enqueue(args, PXLABSRequest::Interactive, QJsonDocument(secrets).toJson(QJsonDocument::Compact));
}

// ---------------------------------------------------------------------------
// Ground station. The CLI owns the file; here it is only read (same rule as the CLI's station_state).

QString PXLABSApi::_readStation()
{
    QString path = QCoreApplication::applicationDirPath() + QStringLiteral("/config/ssh_config.json");
#ifdef Q_OS_WIN
    path = qEnvironmentVariable("APPDATA") + QStringLiteral("/PXLABS/G-Control4/ssh_config.json");
#endif
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) {
        return QStringLiteral("relay");
    }
    const QJsonObject cfg = QJsonDocument::fromJson(file.readAll()).object();
    const QString name = cfg.value(QLatin1String("station")).toString();
    if (name == QLatin1String("relay") || name == QLatin1String("wsl")) {
        return name;
    }
    const QString host = cfg.value(QLatin1String("relay_ip")).toString().trimmed().toLower();
    return host == QLatin1String("127.0.0.1") || host == QLatin1String("localhost") || host == QLatin1String("::1")
        ? QStringLiteral("wsl") : QStringLiteral("relay");
}

PXLABSRequest* PXLABSApi::stationUse(const QString& name)
{
    PXLABSRequest* req = _bus->enqueue({QStringLiteral("station"), QStringLiteral("use"), QStringLiteral("--name"), name});
    // Read the file after every outcome: a timeout can come after the change was written.
    connect(req, &PXLABSRequest::completeChanged, this, [this]() { _stationMayHaveChanged(true); });
    return req;
}

void PXLABSApi::_stationMayHaveChanged(bool reconnect)
{
    const QString now = _readStation();
    if (now == _station) {
        return;
    }
    _station = now;
    if (reconnect) {
        // Live position and AutoNav status still talk to the vehicle over the old station.
        const auto streams = _companion->findChildren<PXLABSStream*>(Qt::FindDirectChildrenOnly);
        for (PXLABSStream* stream : streams) {
            stream->drop();
        }
    }
    emit stationChanged();
}

// ---------------------------------------------------------------------------

PXLABSRequest* PXLABSCompanionNode::switchCamera(const QString& which, bool swap)
{
    // Map the facade's short names to the CLI subcommands.
    QString sub;
    if (which == QLatin1String("front")) {
        sub = QStringLiteral("front-switch");
    } else if (which == QLatin1String("bottom")) {
        sub = QStringLiteral("bottom-switch");
    } else if (which == QLatin1String("split-fb")) {
        sub = QStringLiteral("split-front-bottom");
    } else if (which == QLatin1String("split-bf")) {
        sub = QStringLiteral("split-bottom-front");
    } else {
        sub = which;   // pass through — let the CLI reject anything unexpected
    }

    QStringList args { _name, sub };
    if (swap) {
        args << QStringLiteral("--swap");
    }
    return _run(args);
}

// ---------------------------------------------------------------------------

PXLABSStream* PXLABSCompanionNode::mapLive()
{
    return _spawn({_name, QStringLiteral("map-live")});
}

PXLABSStream* PXLABSCompanionNode::navWatch()
{
    return _spawn({_name, QStringLiteral("nav-watch")}, true);
}

PXLABSStream* PXLABSCompanionNode::mapGet(const QString& name)
{
    return _spawn({_name, QStringLiteral("map-get"), QStringLiteral("--name=") + name});
}

// A pxlabs_cli process outside the command queue (display / read-only jobs only).
PXLABSStream* PXLABSCompanionNode::_spawn(QStringList args, bool keepStdin)
{
    const QString cli = _bus->cliPath();
    QString program = cli;
    if (!cli.endsWith(QLatin1String(".exe"), Qt::CaseInsensitive)) {
        args.prepend(cli);
        program = _bus->pythonPath();
    }
    auto* stream = new PXLABSStream(program, args, this, keepStdin);
    QQmlEngine::setObjectOwnership(stream, QQmlEngine::CppOwnership);
    return stream;
}
