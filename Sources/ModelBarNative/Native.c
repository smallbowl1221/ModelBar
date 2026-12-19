#include "ModelBarNative.h"
#include <arpa/inet.h>
#include <errno.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/host_info.h>
#include <mach/mach_host.h>
#include <netinet/tcp_fsm.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <unistd.h>

int mb_pressure_level(void) {
    int level = 0;
    size_t size = sizeof(level);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, NULL, 0) != 0) {
        return 0;
    }
    return level;
}

MBSystem mb_system(void) {
    MBSystem result = {0};
    size_t size = sizeof(result.total);
    if (sysctlbyname("hw.memsize", &result.total, &size, NULL, 0) != 0) {
        result.total = 0;
    }

    mach_port_t host = mach_host_self();
    vm_statistics64_data_t vm = {0};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count) == KERN_SUCCESS) {
        uint64_t page = vm_kernel_page_size;
        result.wired = (uint64_t)vm.wire_count * page;
        result.compressed = (uint64_t)vm.compressor_page_count * page;
        uint64_t cached_pages = (uint64_t)vm.external_page_count + vm.purgeable_count;
        if (cached_pages >= vm.speculative_count) {
            cached_pages -= vm.speculative_count;
        }
        result.cached = cached_pages * page;
        uint64_t anonymous_pages = vm.internal_page_count;
        anonymous_pages = anonymous_pages > vm.purgeable_count ? anonymous_pages - vm.purgeable_count : 0;
        result.used = anonymous_pages * page + result.wired + result.compressed;
        result.has_vm = true;
    }

    host_cpu_load_info_data_t cpu = {0};
    count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&cpu, &count) == KERN_SUCCESS) {
        memcpy(result.cpu, cpu.cpu_ticks, sizeof(result.cpu));
        result.has_cpu = true;
    }
    mach_port_deallocate(mach_task_self(), host);

    struct xsw_usage swap = {0};
    size = sizeof(swap);
    if (sysctlbyname("vm.swapusage", &swap, &size, NULL, 0) == 0) {
        result.swap = swap.xsu_used;
        result.has_swap = true;
    }
    result.pressure = mb_pressure_level();
    return result;
}

int mb_list_pids(int32_t *out, size_t capacity) {
    return proc_listpids(PROC_ALL_PIDS, 0, out, (int)(capacity * sizeof(*out))) / (int)sizeof(*out);
}

bool mb_process(int32_t pid, MBProcess *out) {
    struct proc_bsdinfo info = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info)) {
        return false;
    }
    *out = (MBProcess){0};
    out->pid = pid;
    out->parent = (int32_t)info.pbi_ppid;
    out->uid = info.pbi_uid;
    out->start_sec = info.pbi_start_tvsec;
    out->start_usec = info.pbi_start_tvusec;
    strlcpy(out->name, info.pbi_name[0] ? info.pbi_name : info.pbi_comm, sizeof(out->name));

    struct rusage_info_v4 usage = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&usage) == 0) {
        out->footprint = usage.ri_phys_footprint;
        out->resident = usage.ri_resident_size;
        out->cpu_nanoseconds = usage.ri_user_time + usage.ri_system_time;
        out->has_usage = true;
        out->has_resident = true;
    } else {
        struct proc_taskinfo task = {0};
        if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, sizeof(task)) == sizeof(task)) {
            out->resident = task.pti_resident_size;
            out->has_resident = true;
        }
    }
    return true;
}

int mb_path(int32_t pid, char *out, size_t capacity) {
    return proc_pidpath(pid, out, (uint32_t)capacity);
}

int mb_arguments(int32_t pid, char *out, size_t capacity) {
    const int query[] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t size = capacity;
    return sysctl((int *)query, 3, out, &size, NULL, 0) == 0 ? (int)size : 0;
}

int mb_local_listeners(int32_t pid, uint16_t *out, size_t capacity) {
    int bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (bytes <= 0) {
        return 0;
    }
    bytes += 32 * sizeof(struct proc_fdinfo);
    struct proc_fdinfo *fds = malloc((size_t)bytes);
    if (fds == NULL) {
        return 0;
    }
    bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, bytes);
    size_t ports = 0;
    for (int index = 0; index < bytes / (int)sizeof(*fds) && ports < capacity; index++) {
        if (fds[index].proc_fdtype != PROX_FDTYPE_SOCKET) {
            continue;
        }
        struct socket_fdinfo socket = {0};
        int length = proc_pidfdinfo(pid, fds[index].proc_fd, PROC_PIDFDSOCKETINFO, &socket, sizeof(socket));
        if (length != sizeof(socket) || socket.psi.soi_kind != SOCKINFO_TCP ||
            socket.psi.soi_proto.pri_tcp.tcpsi_state != TCPS_LISTEN) {
            continue;
        }
        struct in_sockinfo *info = &socket.psi.soi_proto.pri_tcp.tcpsi_ini;
        struct in_addr v4 = info->insi_laddr.ina_46.i46a_addr4;
        struct in6_addr v6 = info->insi_laddr.ina_6;
        bool local4 = (info->insi_vflag & INI_IPV4) &&
            (v4.s_addr == 0 || (ntohl(v4.s_addr) >> 24) == 127);
        bool local6 = (info->insi_vflag & INI_IPV6) &&
            (IN6_IS_ADDR_LOOPBACK(&v6) || IN6_IS_ADDR_UNSPECIFIED(&v6));
        if (local4 || local6) {
            out[ports++] = ntohs((uint16_t)info->insi_lport);
        }
    }
    free(fds);
    return (int)ports;
}

int mb_terminate(int32_t pid, uint64_t seconds, uint64_t microseconds) {
    if (pid <= 1 || pid == getpid() || seconds == 0) {
        return EINVAL;
    }
    struct proc_bsdinfo info = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info) ||
        info.pbi_start_tvsec != seconds || info.pbi_start_tvusec != microseconds) {
        return ESRCH;
    }
    if (info.pbi_uid != geteuid() || info.pbi_ruid != geteuid()) {
        return EPERM;
    }
    return kill(pid, SIGTERM) == 0 ? 0 : errno;
}

int mb_working_directory(int32_t pid, char *out, size_t capacity) {
    struct proc_vnodepathinfo info = {0};
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, sizeof(info)) != sizeof(info)) {
        return 0;
    }
    return (int)strlcpy(out, info.pvi_cdir.vip_path, capacity);
}
