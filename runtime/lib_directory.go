// Files and directories, for System.Directory, over Go's os. A program gets
// this part of the runtime only if it uses one of its functions; see
// runtime.go.
package main

import (
	rt_errors "errors"
	rt_io "io"
	rt_fs "io/fs"
	rt_os "os"
	rt_filepath "path/filepath"
	rt_syscall "syscall"
	rt_time "time"
)

// --- runtime ---

// The names in a directory, in order, without "." and "..".
func rt_listDirectory(dir string) (List[string], error) {
	entries, err := rt_os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	names := make([]string, len(entries))
	for i, e := range entries {
		names[i] = e.Name()
	}
	return rt_stringList(names), nil
}

// The files under a directory, going into the directories inside that
// enter accepts, given their paths. A link is a file, so a link to a
// directory above it is no endless walk.
func rt_listFilesInside(enter func(string) IO[bool], dir string) (List[string], error) {
	var files []string
	var walk func(dir string) error
	walk = func(dir string) error {
		entries, err := rt_os.ReadDir(dir)
		if err != nil {
			return err
		}
		for _, e := range entries {
			path := rt_filepath.Join(dir, e.Name())
			if !e.IsDir() {
				files = append(files, path)
			} else if rt_run(enter(path)) {
				if err := walk(path); err != nil {
					return err
				}
			}
		}
		return nil
	}
	err := walk(dir)
	return rt_stringList(files), err
}

func rt_createDirectory(dir string) error { return rt_os.Mkdir(dir, 0o777) }

func rt_createDirectoryIfMissing(parents bool, dir string) error {
	if parents {
		return rt_os.MkdirAll(dir, 0o777)
	}
	err := rt_os.Mkdir(dir, 0o777)
	if rt_errors.Is(err, rt_fs.ErrExist) && rt_doesDirectoryExist(dir) {
		return nil
	}
	return err
}

func rt_doesPathExist(path string) bool {
	_, err := rt_os.Stat(path)
	return err == nil
}

func rt_doesFileExist(path string) bool {
	info, err := rt_os.Stat(path)
	return err == nil && !info.IsDir()
}

func rt_doesDirectoryExist(path string) bool {
	info, err := rt_os.Stat(path)
	return err == nil && info.IsDir()
}

// Go's os.Remove and os.Rename take files and directories alike; these say
// which one the path has to be. The path itself is looked at, not what it
// links to.
func rt_mustBe(directory bool, op, path string) error {
	info, err := rt_os.Lstat(path)
	switch {
	case err != nil:
		return err
	case info.IsDir() && !directory:
		return &rt_fs.PathError{Op: op, Path: path, Err: rt_syscall.EISDIR}
	case !info.IsDir() && directory:
		return &rt_fs.PathError{Op: op, Path: path, Err: rt_syscall.ENOTDIR}
	}
	return nil
}

func rt_remove(directory bool, path string) error {
	if err := rt_mustBe(directory, "remove", path); err != nil {
		return err
	}
	return rt_os.Remove(path)
}

func rt_removeDirectoryRecursive(dir string) error {
	if err := rt_mustBe(true, "remove", dir); err != nil {
		return err
	}
	return rt_os.RemoveAll(dir)
}

func rt_removePathForcibly(path string) error { return rt_os.RemoveAll(path) }

func rt_rename(directory bool, from, to string) error {
	if err := rt_mustBe(directory, "rename", from); err != nil {
		return err
	}
	return rt_os.Rename(from, to)
}

func rt_renamePath(from, to string) error { return rt_os.Rename(from, to) }

// Copies the file to a new one beside the target, with its permissions, and
// then puts that in the target's place: nobody sees it half written, a
// failure leaves what was there, and a file can be copied to itself.
func rt_copyFile(from, to string) error {
	src, err := rt_os.Open(from)
	if err != nil {
		return err
	}
	defer src.Close()
	info, err := src.Stat()
	if err != nil {
		return err
	}
	if info.IsDir() {
		return &rt_fs.PathError{Op: "copy", Path: from, Err: rt_syscall.EISDIR}
	}
	if rt_doesDirectoryExist(to) {
		return &rt_fs.PathError{Op: "copy", Path: to, Err: rt_syscall.EISDIR}
	}
	tmp, err := rt_os.CreateTemp(rt_filepath.Dir(to), ".copy-*")
	if err != nil {
		return err
	}
	_, err = rt_io.Copy(tmp, src)
	if err == nil {
		err = tmp.Chmod(info.Mode().Perm())
	}
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = rt_os.Rename(tmp.Name(), to)
	}
	if err != nil {
		rt_os.Remove(tmp.Name())
	}
	return err
}

func rt_getFileSize(path string) (rt_Int, error) {
	info, err := rt_os.Stat(path)
	if err != nil {
		return 0, err
	}
	return rt_Int(info.Size()), nil
}

func rt_getModificationTime(path string) (rt_time.Time, error) {
	info, err := rt_os.Stat(path)
	if err != nil {
		return rt_time.Time{}, err
	}
	return info.ModTime(), nil
}

func rt_setModificationTime(path string, t rt_time.Time) error {
	return rt_os.Chtimes(path, rt_time.Time{}, t)
}

func rt_getCurrentDirectory() (string, error) { return rt_os.Getwd() }
func rt_setCurrentDirectory(dir string) error { return rt_os.Chdir(dir) }
func rt_getHomeDirectory() (string, error)    { return rt_os.UserHomeDir() }
func rt_getTemporaryDirectory() string        { return rt_os.TempDir() }

// The path with every link followed, from the root. What is not there has
// no such path.
func rt_canonicalizePath(path string) (string, error) {
	p, err := rt_filepath.EvalSymlinks(path)
	if err != nil || rt_filepath.IsAbs(p) {
		return p, err
	}
	dir, err := rt_os.Getwd()
	if err == nil {
		dir, err = rt_filepath.EvalSymlinks(dir)
	}
	return rt_filepath.Join(dir, p), err
}

// A new file, empty, that only the user can read and write.
func rt_createTempFile(dir, name string) (string, error) {
	f, err := rt_os.CreateTemp(dir, name)
	if err != nil {
		return "", err
	}
	return f.Name(), f.Close()
}

func rt_createTempDirectory(dir, name string) (string, error) { return rt_os.MkdirTemp(dir, name) }
