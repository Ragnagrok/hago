# Control.Concurrent.MVar

MVars, under the module that Haskell gives them: they are those of
Control.Concurrent.

Its source is [`lib/Control/Concurrent/MVar.hgo`](../../lib/Control/Concurrent/MVar.hgo).

```haskell
swapMVar :: MVar a -> a -> IO a
```

Puts a value in the place of the one there is, and gives that one.

## Re-exported

- From [Control.Concurrent](Control.Concurrent.md): `modifyMVar`, `modifyMVar_`, `newEmptyMVar`, `newMVar`, `putMVar`, `readMVar`, `takeMVar`, `tryPutMVar`, `tryReadMVar`, `tryTakeMVar`, `withMVar`, `MVar`.
