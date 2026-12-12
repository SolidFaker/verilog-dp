/*
 * compatibility shim for VCS releases on glibc >= 2.34
 *
 * Some VCS releases link an object that references the non-standard glibc
 * function pthread_yield(). glibc removed that symbol
 * in 2.34, so the VCS link step fails with "undefined reference to
 * pthread_yield". Compile this file and pass the object to VCS:
 *
 *   vcs ... -LDFLAGS "<path>/vcs_pthread_yield_shim.o"
 */
#include <sched.h>

int pthread_yield(void)
{
    return sched_yield();
}
