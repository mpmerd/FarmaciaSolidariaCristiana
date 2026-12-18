using Microsoft.AspNetCore.Identity.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore;
using FarmaciaSolidariaCristiana.Models;

namespace FarmaciaSolidariaCristiana.Data
{
    public class ApplicationDbContext : IdentityDbContext
    {
        public ApplicationDbContext(DbContextOptions<ApplicationDbContext> options)
            : base(options)
        {
        }

        public DbSet<Medicine> Medicines { get; set; }
        public DbSet<Supply> Supplies { get; set; }
        public DbSet<Delivery> Deliveries { get; set; }
        public DbSet<Donation> Donations { get; set; }
        public DbSet<Patient> Patients { get; set; }
        public DbSet<PatientDocument> PatientDocuments { get; set; }
        public DbSet<Sponsor> Sponsors { get; set; }
        public DbSet<Turno> Turnos { get; set; }
        public DbSet<TurnoMedicamento> TurnoMedicamentos { get; set; }
        public DbSet<TurnoInsumo> TurnoInsumos { get; set; }
        public DbSet<TurnoDocumento> TurnoDocumentos { get; set; }
        public DbSet<FechaBloqueada> FechasBloqueadas { get; set; }
        public DbSet<NavbarDecoration> NavbarDecorations { get; set; }
        public DbSet<UserDeviceToken> UserDeviceTokens { get; set; }
        public DbSet<PendingNotification> PendingNotifications { get; set; }
        public DbSet<BroadcastEmailQueueItem> BroadcastEmailQueueItems { get; set; }
        public DbSet<RefreshToken> RefreshTokens { get; set; }

        protected override void OnModelCreating(ModelBuilder modelBuilder)
        {
            base.OnModelCreating(modelBuilder);

            // Configure relationships
            modelBuilder.Entity<Delivery>()
                .HasOne(d => d.Medicine)
                .WithMany(m => m.Deliveries)
                .HasForeignKey(d => d.MedicineId)
                .OnDelete(DeleteBehavior.Restrict);

            modelBuilder.Entity<Delivery>()
                .HasOne(d => d.Patient)
                .WithMany(p => p.Deliveries)
                .HasForeignKey(d => d.PatientId)
                .OnDelete(DeleteBehavior.Restrict);

            modelBuilder.Entity<Donation>()
                .HasOne(d => d.Medicine)
                .WithMany(m => m.Donations)
                .HasForeignKey(d => d.MedicineId)
                .OnDelete(DeleteBehavior.Restrict);

            modelBuilder.Entity<PatientDocument>()
                .HasOne(pd => pd.Patient)
                .WithMany(p => p.Documents)
                .HasForeignKey(pd => pd.PatientId)
                .OnDelete(DeleteBehavior.Cascade);

            // Configure Turno relationships
            modelBuilder.Entity<Turno>()
                .HasOne(t => t.User)
                .WithMany()
                .HasForeignKey(t => t.UserId)
                .OnDelete(DeleteBehavior.Restrict);

            modelBuilder.Entity<Turno>()
                .HasOne(t => t.RevisadoPor)
                .WithMany()
                .HasForeignKey(t => t.RevisadoPorId)
                .OnDelete(DeleteBehavior.Restrict);

            // Configure TurnoMedicamento relationships
            modelBuilder.Entity<TurnoMedicamento>()
                .HasOne(tm => tm.Turno)
                .WithMany(t => t.Medicamentos)
                .HasForeignKey(tm => tm.TurnoId)
                .OnDelete(DeleteBehavior.Cascade);

            modelBuilder.Entity<TurnoMedicamento>()
                .HasOne(tm => tm.Medicine)
                .WithMany()
                .HasForeignKey(tm => tm.MedicineId)
                .OnDelete(DeleteBehavior.Restrict);

            // Configure TurnoInsumo relationships
            modelBuilder.Entity<TurnoInsumo>()
                .HasOne(ti => ti.Turno)
                .WithMany(t => t.Insumos)
                .HasForeignKey(ti => ti.TurnoId)
                .OnDelete(DeleteBehavior.Cascade);

            modelBuilder.Entity<TurnoInsumo>()
                .HasOne(ti => ti.Supply)
                .WithMany()
                .HasForeignKey(ti => ti.SupplyId)
                .OnDelete(DeleteBehavior.Restrict);

            // Configure TurnoDocumento relationships
            modelBuilder.Entity<TurnoDocumento>()
                .HasOne(td => td.Turno)
                .WithMany(t => t.Documentos)
                .HasForeignKey(td => td.TurnoId)
                .OnDelete(DeleteBehavior.Cascade);

            // Configure decimal precision for Patient vitals
            modelBuilder.Entity<Patient>()
                .Property(p => p.Weight)
                .HasPrecision(5, 2); // Max 999.99 kg

            modelBuilder.Entity<Patient>()
                .Property(p => p.Height)
                .HasPrecision(5, 2); // Max 999.99 cm

            // Configure Patient loan block relationship
            modelBuilder.Entity<Patient>()
                .HasOne(p => p.LoanUnblockedByUser)
                .WithMany()
                .HasForeignKey(p => p.LoanUnblockedByUserId)
                .OnDelete(DeleteBehavior.SetNull)
                .IsRequired(false);

            // Configure FechaBloqueada
            modelBuilder.Entity<FechaBloqueada>()
                .HasIndex(f => f.Fecha)
                .IsUnique();

            modelBuilder.Entity<FechaBloqueada>()
                .HasOne(f => f.Usuario)
                .WithMany()
                .HasForeignKey(f => f.UsuarioId)
                .OnDelete(DeleteBehavior.Restrict);

            // Configure NavbarDecoration - solo una puede estar activa a la vez
            modelBuilder.Entity<NavbarDecoration>()
                .HasIndex(nd => nd.IsActive);

            // Configure UserDeviceToken
            modelBuilder.Entity<UserDeviceToken>()
                .HasIndex(t => new { t.UserId, t.OneSignalPlayerId })
                .IsUnique();

            // Configure BroadcastEmailQueueItem (cola persistente de emails de broadcast)
            // Índice del picker del processor: ítem pendiente más antiguo (TOP 1)
            modelBuilder.Entity<BroadcastEmailQueueItem>()
                .HasIndex(i => new { i.Status, i.Id });

            // Conteo diario de enviados (tope BroadcastEmailDailyMax)
            modelBuilder.Entity<BroadcastEmailQueueItem>()
                .HasIndex(i => i.SentAtUtc);

            modelBuilder.Entity<UserDeviceToken>()
                .HasIndex(t => t.OneSignalPlayerId);

            modelBuilder.Entity<UserDeviceToken>()
                .HasOne(t => t.User)
                .WithMany()
                .HasForeignKey(t => t.UserId)
                .OnDelete(DeleteBehavior.Cascade);

            // Configure RefreshToken: un hash único por token; se borra con el usuario
            modelBuilder.Entity<RefreshToken>()
                .HasIndex(t => t.TokenHash)
                .IsUnique();

            modelBuilder.Entity<RefreshToken>()
                .HasIndex(t => t.UserId);

            modelBuilder.Entity<RefreshToken>()
                .HasOne(t => t.User)
                .WithMany()
                .HasForeignKey(t => t.UserId)
                .OnDelete(DeleteBehavior.Cascade);
        }
    }
}
