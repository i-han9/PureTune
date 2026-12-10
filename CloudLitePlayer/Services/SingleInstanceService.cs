namespace CloudLitePlayer.Services;

/// <summary>
/// 单实例锁与“唤醒已有实例”事件。
/// </summary>
public sealed class SingleInstanceService : IDisposable
{
    private const string MutexName = @"Local\PureTune_SingleInstance_Mutex_v1";
    private const string EventName = @"Local\PureTune_ShowMainWindow_Event_v1";

    private readonly Mutex _mutex;
    private readonly EventWaitHandle _showEvent;
    private readonly ManualResetEvent _stopEvent = new(false);
    private Task? _listener;
    private int _disposed;

    private SingleInstanceService(Mutex mutex, EventWaitHandle showEvent)
    {
        _mutex = mutex;
        _showEvent = showEvent;
    }

    public static bool TryAcquire(out SingleInstanceService? instance)
    {
        instance = null;
        Mutex? mutex = null;
        bool createdNew;

        try
        {
            // 不申请所有权：命名内核对象的存活即代表实例存活，
            // 一旦申请所有权，未持有时 ReleaseMutex 必然抛异常，句柄语义也会错乱。
            mutex = new Mutex(false, MutexName, out createdNew);
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("SingleInstanceService", "Mutex acquisition failed", ex);
            mutex?.Dispose();
            instance = null;
            return true;
        }

        if (!createdNew)
        {
            try
            {
                using var existing = EventWaitHandle.OpenExisting(EventName);
                existing.Set();
            }
            catch
            {
                // 旧实例尚未创建事件或已退出，静默忽略。
            }

            mutex.Dispose();
            return false;
        }

        EventWaitHandle? showEvent = null;
        try
        {
            showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, EventName);
            instance = new SingleInstanceService(mutex, showEvent);
            return true;
        }
        catch (Exception ex)
        {
            DiagnosticLogger.Error("SingleInstanceService", "Show event creation failed", ex);
            showEvent?.Dispose();
            mutex.Dispose();
            instance = null;
            return true;
        }
    }

    public event Action? ActivateRequested;

    public void StartListening()
    {
        if (Volatile.Read(ref _disposed) != 0 || _listener != null)
            return;

        _listener = Task.Factory.StartNew(
            Listen,
            CancellationToken.None,
            TaskCreationOptions.LongRunning,
            TaskScheduler.Default);
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0)
            return;

        try
        {
            _stopEvent.Set();
        }
        catch
        {
        }

        Task? listener = _listener;
        if (listener != null)
        {
            try
            {
                listener.Wait(500);
            }
            catch
            {
            }
        }

        try
        {
            _showEvent.Dispose();
        }
        catch
        {
        }

        try
        {
            _stopEvent.Dispose();
        }
        catch
        {
        }

        // 未申请所有权，句柄关闭即让出命名对象，无需 ReleaseMutex。
        try
        {
            _mutex.Dispose();
        }
        catch
        {
        }
    }

    private void Listen()
    {
        WaitHandle[] handles = { _showEvent, _stopEvent };

        while (Volatile.Read(ref _disposed) == 0)
        {
            int signaled;
            try
            {
                signaled = WaitHandle.WaitAny(handles);
            }
            catch (ObjectDisposedException)
            {
                break;
            }
            catch (Exception ex)
            {
                DiagnosticLogger.Error("SingleInstanceService", "WaitAny failed", ex);
                break;
            }

            if (signaled == 1)
                break;

            if (signaled == 0)
            {
                try
                {
                    ActivateRequested?.Invoke();
                }
                catch (Exception ex)
                {
                    DiagnosticLogger.Error("SingleInstanceService", "ActivateRequested failed", ex);
                }
            }
        }
    }
}
