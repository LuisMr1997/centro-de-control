import Foundation
import Testing
@testable import Centro_de_Control

/// `levantar-local.sh tareas-json` (S25 contract) parsed into tasks, runner and selection.
struct StackTaskJSONTests {
    static let sampleJSON = """
    {"selection":["TValidacionESB.ejecutar","TareaProgramadaSyncPocket.syncConteosPocket"],
     "runner":{"port":38093,"up":false},
     "tasks":[
      {"id":"TareaProgramadaSyncPocket.syncConteosPocket","fqn":"com.example.erp.tareasprogramadas.programadortareas.tareas.TareaProgramadaSyncPocket.syncConteosPocket",
       "schedule":"fixedRate = 60000","cron":null,"fixedRate":60000,"fixedDelay":null,"key":null,"active":true,"scheduled":true,
       "lastRun":{"status":"EXITOSO","at":"2026-11-19T15:53:09-05:00","logId":495079}},
      {"id":"TValidacionESB.ejecutar","fqn":"com.example.erp.tareasprogramadas.programadortareas.tareas.TValidacionESB.ejecutar",
       "schedule":"cron = 0 0 0/1 ? * *","cron":"0 0 0/1 ? * *","fixedRate":null,"fixedDelay":null,"key":null,"active":true,"scheduled":true,
       "lastRun":{"status":"FALLIDO","at":"2026-11-19T20:00:00.123Z","logId":12}},
      {"id":"TCierreDiario.cerrarDia","fqn":"com.example.erp.tareasprogramadas.programadortareas.tareas.TCierreDiario.cerrarDia",
       "schedule":"cron = ${cierre.cron}","cron":"0 0 3 ? * ?","fixedRate":null,"fixedDelay":null,"key":"cierre.cron","active":false,"scheduled":false,
       "lastRun":null}
     ]}
    """

    private func snapshot() throws -> TaskSnapshot { try StackTaskProvider.parse(Data(Self.sampleJSON.utf8)) }

    @Test("json: 3 tasks")
    func threeTasks() throws { #expect(try snapshot().tasks.count == 3) }

    @Test("json: runner down on 38093")
    func runnerDown() throws { #expect(try snapshot().runner == RunnerState(port: 38093, up: false)) }

    @Test("json: selection is a list")
    func selectionList() throws {
        let snap = try snapshot()
        #expect(!snap.allSelected && snap.tasks.filter(\.active).count == 2)
    }

    @Test("json: fixedRate 60000 -> cada 60 s")
    func fixedRate() throws { #expect(try snapshot().tasks[0].schedule == .every(seconds: 60)) }

    @Test("json: name humanized")
    func nameHumanized() throws { #expect(try snapshot().tasks[0].name == "Sync conteos pocket") }

    @Test("json: EXITOSO with logId")
    func succeeded() throws {
        let t0 = try snapshot().tasks[0]
        #expect(t0.lastRun?.status == .succeeded && t0.lastRun?.logId == 495079)
    }

    @Test("json: FALLIDO parsed")
    func failed() throws {
        let t1 = try snapshot().tasks[1]
        #expect(t1.lastRun?.status == .failed && t1.lastRun?.at != nil)
    }

    @Test("json: lastRun null")
    func lastRunNull() throws {
        let t2 = try snapshot().tasks[2]
        #expect(t2.lastRun == nil && !t2.active && !t2.scheduled)
    }

    @Test("json: cron wins over key")
    func cronWins() throws { #expect(try snapshot().tasks[2].schedule == .daily(hour: 3, minute: 0)) }

    @Test("log: line of the task matches")
    func logMatches() throws {
        let t0 = try snapshot().tasks[0]
        #expect(t0.matches(logLine: "INFO Aspect - Tarea programada \(t0.fqn ?? "") con ID 495080 finaliza con estado EXITOSO"))
    }

    @Test("log: other task does not match")
    func logOtherTask() throws {
        #expect(!(try snapshot().tasks[2]).matches(logLine: "Tarea programada com.example.erp.X.TCierreDiario.cerrarDiaExtra con ID 1"))
    }

    @Test("json: selection todas")
    func selectionAll() throws {
        let all = try StackTaskProvider.parse(Data(#"{"selection":"todas","runner":{"port":38093,"up":true},"tasks":[{"id":"A.b","fqn":"x.A.b","schedule":"","cron":null,"fixedRate":null,"fixedDelay":5000,"key":null,"active":true,"scheduled":true,"lastRun":null}]}"#.utf8))
        #expect(all.allSelected && all.runner?.up == true)
    }
}

/// Schedules of every stack humanized («cada 5 min», «todos los días 03:00»); the text is checked in Spanish only.
struct TaskScheduleTests {
    @Test("schedule humanized", arguments: [
        ("fixedRate 60000", .millis(60000), .every(seconds: 60), "cada 60 s"),
        ("fixedDelay 300000", .millis(300000), .every(seconds: 300), "cada 5 min"),
        ("cron 0 0 3 ? * ?", .cron("0 0 3 ? * ?"), .daily(hour: 3, minute: 0), "todos los días 03:00"),
        ("cron 0 0 0/1 ? * *", .cron("0 0 0/1 ? * *"), .every(seconds: 3600), "cada hora"),
        ("cron */30 * * * * *", .cron("*/30 * * * * *"), .every(seconds: 30), "cada 30 s"),
        ("cron 0 */15 * * * *", .cron("0 */15 * * * *"), .every(seconds: 900), "cada 15 min"),
        ("cron 5 fields 30 2 * * *", .cron("30 2 * * *"), .daily(hour: 2, minute: 30), "todos los días 02:30"),
        ("cron weekdays", .cron("0 30 8 ? * MON-FRI"), .cron("0 30 8 ? * MON-FRI"), "cron 0 30 8 ? * MON-FRI"),
        ("nest EVERY_5_MINUTES", .nest("CronExpression.EVERY_5_MINUTES"), .every(seconds: 300), "cada 5 min"),
        ("nest EVERY_HOUR", .nest("CronExpression.EVERY_HOUR"), .every(seconds: 3600), "cada hora"),
        ("nest EVERY_DAY_AT_1AM", .nest("CronExpression.EVERY_DAY_AT_1AM"), .daily(hour: 1, minute: 0), "todos los días 01:00"),
    ] as [(String, TaskSchedule, TaskSchedule, String)])
    func humanize(_ name: String, _ source: TaskSchedule, _ want: TaskSchedule, _ text: String) {
        let spanish = Locale.preferredLanguages.first?.hasPrefix("es") ?? true
        let got = TaskSchedule.humanize(source)
        #expect(got == want && (!spanish || got.text == text), "\(name): \(got) '\(got.text)'")
    }
}

/// Static task scanners (Spring @Scheduled, NestJS @Cron) and provider detection on scratch repos.
struct TaskScannerTests {
    let scratch = ScratchFolder("tasks")
    var spring: String { scratch.path + "/spring" }
    var nest: String { scratch.path + "/nest" }
    var stack: String { scratch.path + "/erp" }

    init() {
        scratch.write("spring/src/main/resources/application.properties", "server.port=8080\njob.rate = 300000\n")
        scratch.write("spring/src/main/java/com/x/jobs/StockJobs.java", """
        package com.x.jobs;
        /** Runs {@code @Scheduled} methods, see @Scheduled(cron = "x"). */
        public class StockJobs {
            // @Scheduled(cron = "0 0 1 * * *")
            // public void old() {}
            @Scheduled(fixedRateString = "${job.rate}")
            @SchedulerLock(name = "stock", lockAtMostFor = "PT5M")
            public void syncStock() {
                String s = "@Scheduled(cron = \\"0 0 4 * * *\\")";
            }
            /*
            @Scheduled(cron = "0 0 2 * * *")
            public void disabled() {}
            */
        }
        """)
        scratch.write("nest/apps/api/package.json", #"{"dependencies":{"@nestjs/common":"^10","@nestjs/schedule":"^4"}}"#)
        scratch.write("nest/apps/api/src/reminder.scheduler.ts", """
        import { Cron, CronExpression } from '@nestjs/schedule';
        @Injectable()
        export class ReminderScheduler {
          // @Cron(CronExpression.EVERY_HOUR)
          @Cron(CronExpression.EVERY_5_MINUTES)
          async sendReminders(): Promise<void> {}
        }
        """)
        scratch.write("erp/docs_lm/levantar-local.sh", "#!/bin/bash\n")
    }

    @Test("spring: 1 task (comments excluded)")
    func springCount() { #expect(SpringScheduledProvider(root: spring).scan().count == 1) }

    @Test("spring: id Clase.metodo")
    func springId() throws { #expect(try #require(SpringScheduledProvider(root: spring).scan().first).id == "StockJobs.syncStock") }

    @Test("spring: ${job.rate} resolved -> cada 5 min")
    func springPlaceholder() throws {
        #expect(try #require(SpringScheduledProvider(root: spring).scan().first).schedule == .every(seconds: 300))
    }

    @Test("spring: source line")
    func springSourceLine() throws {
        let t = try #require(SpringScheduledProvider(root: spring).scan().first)
        #expect(t.source?.line == 6 && t.source?.file.hasSuffix("StockJobs.java") == true)
    }

    @Test("nest: 1 task")
    func nestCount() { #expect(NestCronProvider(root: nest).scan().count == 1) }

    @Test("nest: id Clase.metodo")
    func nestId() throws { #expect(try #require(NestCronProvider(root: nest).scan().first).id == "ReminderScheduler.sendReminders") }

    @Test("nest: EVERY_5_MINUTES -> cada 5 min")
    func nestSchedule() throws { #expect(try #require(NestCronProvider(root: nest).scan().first).schedule == .every(seconds: 300)) }

    @Test("detect: ERP launcher -> erp")
    func detectStack() { #expect(TaskProviders.detect(path: stack, stackScript: stack + "/docs_lm/levantar-local.sh")?.kind == .stack) }

    @Test("detect: @Scheduled -> spring")
    func detectSpring() { #expect(TaskProviders.detect(path: spring, stackScript: nil)?.kind == .spring) }

    @Test("detect: @nestjs/schedule -> nest")
    func detectNest() { #expect(TaskProviders.detect(path: nest, stackScript: nil)?.kind == .nest) }

    @Test("detect: nothing -> nil")
    func detectNothing() { #expect(TaskProviders.detect(path: scratch.path + "/none", stackScript: nil) == nil) }
}
