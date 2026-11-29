/* version.c - what mGBA's build generates from src/core/version.c.in, for
 * the commit this repository builds (extern/mgba, the 0.10.5 release). mGBA
 * prints these in its logs and writes them into its own savestates; Chimera
 * uses neither, and the core's version is the package's.
 *
 * SPDX-License-Identifier: MPL-2.0 (the values are mGBA's; the file follows
 * src/core/version.c.in) */
#include <mgba/core/version.h>

MGBA_EXPORT const char* const gitCommit = "26b7884bc25a5933960f3cdcd98bac1ae14d42e2";
MGBA_EXPORT const char* const gitCommitShort = "26b7884b";
MGBA_EXPORT const char* const gitBranch = "0.10.5";
MGBA_EXPORT const int gitRevision = -1;
MGBA_EXPORT const char* const binaryName = "mgba";
MGBA_EXPORT const char* const projectName = "mGBA";
MGBA_EXPORT const char* const projectVersion = "0.10.5";
