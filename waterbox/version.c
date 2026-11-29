/* version.c - what mGBA's build generates from src/core/version.c.in, for
 * the commit this repository builds (extern/mgba: mGBA's master branch at
 * c4fe856f, 2026-11-25, which is not a release). mGBA prints these in its
 * logs and writes them into its own savestates; Chimera uses neither, and the
 * core's version is the package's.
 *
 * SPDX-License-Identifier: MPL-2.0 (the values are mGBA's; the file follows
 * src/core/version.c.in) */
#include <mgba/core/version.h>

MGBA_EXPORT const char* const gitCommit = "c4fe856f2b33d116b8f54267359d4c81653759f6";
MGBA_EXPORT const char* const gitCommitShort = "c4fe856f";
MGBA_EXPORT const char* const gitBranch = "master";
MGBA_EXPORT const int gitRevision = -1;
MGBA_EXPORT const char* const binaryName = "mgba";
MGBA_EXPORT const char* const projectName = "mGBA";
MGBA_EXPORT const char* const projectVersion = "0.11-c4fe856f";
